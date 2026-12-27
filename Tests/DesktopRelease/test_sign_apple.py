"""Check the Apple release path with local unsigned packages and no Apple credentials."""
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unicodedata
import unittest
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parents[2]
TEAM = "TEAM123456"
APPLICATION = f"Developer ID Application: Fixture ({TEAM})"
INSTALLER = f"Developer ID Installer: Fixture ({TEAM})"

# The fixture strips signing arguments before invoking the real package builder.
TOOL = r'''#!/usr/bin/env python3
import json, os, plistlib, sys
from pathlib import Path

tool = Path(sys.argv[0]).name
args = sys.argv[1:]
with open("calls", "a") as log:
    print(json.dumps([tool, *args]), file=log)
if tool == "codesign" and "--display" in args:
    print("TeamIdentifier=" + os.environ["APPLE_TEAM_ID"], file=sys.stderr)
elif tool == "pkgbuild":
    assert args[-4:-1] == ["--sign", os.environ["APPLE_INSTALLER_IDENTITY"], "--timestamp"]
    os.execv("/usr/bin/pkgbuild", ["pkgbuild", *args[:-6], args[-1]])
elif tool == "pkgutil":
    assert args[0] == "--check-signature"
    print("    1. " + os.environ["APPLE_INSTALLER_IDENTITY"])
elif tool == "xcrun" and args[0] == "notarytool":
    if args[1] == "submit":
        assert Path(args[2]).is_file()
        plistlib.dump({"id": Path(args[2]).suffix}, sys.stdout.buffer)
    elif args[1] == "wait":
        if args[2] == os.environ.get("TIMEOUT"):
            sys.exit(1)
        status = "Invalid" if args[2] == os.environ.get("REJECT") else "Accepted"
        plistlib.dump({"status": status}, sys.stdout.buffer)
elif tool == "xcrun" and args[:2] == ["stapler", "staple"] and args[2].endswith(".app"):
    (Path(args[2]) / "Contents/ticket").touch()
elif tool == "spctl" and args[2] == os.environ.get("BLOCK"):
    sys.exit(1)
'''


@unittest.skipUnless(sys.platform == "darwin", "Requires macOS pkgbuild and pkgutil")
class AppleSigning(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory(prefix="apple release ")))
        scripts = self.root / "script/desktop"
        scripts.mkdir(parents=True)
        for filename in ["sign_apple.sh", "verify.py"]:
            shutil.copy(ROOT / "script/desktop" / filename, scripts)
        tools = self.root / "bin"
        tools.mkdir()
        for name in ["codesign", "pkgbuild", "pkgutil", "xcrun", "spctl"]:
            tool = tools / name
            tool.write_text(TOOL)
            tool.chmod(0o755)
        self.assets = self.root / "dist/release/assets"
        self.assets.mkdir(parents=True)
        self.calls = self.root / "calls"
        key = self.root / "fixture key.p8"
        key.write_text("fixture")
        self.env = dict(PATH=f"{tools}:{os.environ['PATH']}", APPLE_TEAM_ID=TEAM,
                        APPLE_APPLICATION_IDENTITY=APPLICATION, APPLE_INSTALLER_IDENTITY=INSTALLER,
                        APPLE_KEYCHAIN=str(self.root / "test.keychain-db"),
                        APPLE_API_KEY_FILE=str(key), APPLE_API_KEY_ID="TEST", APPLE_API_ISSUER_ID="TEST")

    def sign(self, beta=True, build="42", staged=True, version=None, **env):
        release = "1.2.3" + ("-beta.2" if beta else "")
        contents = self.assets.parent / "파도파도.staged/Contents"
        contents.mkdir(parents=True, exist_ok=True)
        info = dict(R6StagedBuild=staged, CFBundleIdentifier="com.opqrapp.r6.prod",
                    CFBundleName="파도파도", CFBundleDisplayName="파도파도",
                    R6ReleaseVersion=version or release,
                    CFBundleShortVersionString="1.2.3", CFBundleVersion="42", CFBundlePackageType="APPL")
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        tag = "desktop-v" + release
        result = subprocess.run(["script/desktop/sign_apple.sh", tag, build], cwd=self.root,
                                env=self.env | env, capture_output=True, text=True, timeout=30)
        self.assertFalse(list(self.assets.parent.glob("notary.*")))
        return result

    def test_both_channels_sign_inside_out_and_package_only_the_stapled_app(self):
        name = "파도파도.app"
        for channel, suffix in [("beta", "-beta.2"), ("prod", "")]:
            with self.subTest(channel=channel):
                self.calls.write_text("")
                result = self.sign(beta=channel == "beta")
                self.assertEqual(result.returncode, 0, result.stderr)
                calls = [json.loads(line) for line in self.calls.read_text().splitlines()]
                signed = [cmd for cmd in calls if cmd[:2] == ["codesign", "--force"]]
                self.assertEqual([Path(cmd[-1]).name for cmd in signed],
                                 ["Installer.xpc", "Downloader.xpc", "Autoupdate", "Updater.app",
                                  "Sparkle.framework", name])
                for cmd in signed:
                    self.assertEqual(cmd[2:7], ["--sign", APPLICATION, "--timestamp", "--options", "runtime"])
                self.assertIn("--preserve-metadata=entitlements", signed[1])
                self.assertEqual([Path(cmd[3]).suffix for cmd in calls if cmd[1:3] == ["stapler", "validate"]],
                                 [".app", ".pkg"])
                archive = self.assets / f"r6-1.2.3{suffix}-macos-arm64.pkg"
                expanded = self.root / channel
                subprocess.run(["/usr/sbin/pkgutil", "--expand-full", archive, expanded], check=True)
                info = ElementTree.parse(expanded / "PackageInfo").getroot()
                self.assertEqual(info.get("identifier"), "com.opqrapp.r6.prod.installer")
                self.assertEqual(info.get("version"), "1.2.3.42")
                self.assertEqual(info.get("install-location"), "/Applications")
                self.assertIsNone(info.find("relocate/bundle"))
                for rule in ["bundle-version", "strict-identifier", "upgrade-bundle"]:
                    self.assertEqual(info.find(f"{rule}/bundle").get("id"), "com.opqrapp.r6.prod")
                payload = expanded / "Payload"
                self.assertEqual([unicodedata.normalize("NFC", app.name) for app in payload.iterdir()], [name])
                self.assertTrue((payload / name / "Contents/ticket").is_file())
                for parent in (payload, self.assets.parent):
                    plist = plistlib.loads((parent / name / "Contents/Info.plist").read_bytes())
                    self.assertNotIn("R6StagedBuild", plist)
                    self.assertEqual(plist["CFBundleIdentifier"], "com.opqrapp.r6.prod")
                    self.assertEqual(plist["R6ReleaseVersion"], "1.2.3" + suffix)

    def test_rejects_unstaged_or_mismatched_build_and_team_before_signing(self):
        self.assertNotEqual(self.sign(staged=False).returncode, 0)
        self.assertNotEqual(self.sign(build="43").returncode, 0)
        self.assertNotEqual(self.sign(version="1.2.3").returncode, 0)
        self.assertNotEqual(self.sign(APPLE_TEAM_ID="OTHER12345").returncode, 0)
        self.assertFalse(self.calls.exists())

    def test_rejected_or_timed_out_notarization_and_gatekeeper_never_publish(self):
        for env in [{"REJECT": ".zip"}, {"REJECT": ".pkg"}, {"TIMEOUT": ".zip"}, {"BLOCK": "install"}]:
            with self.subTest(env=env):
                self.calls.write_text("")
                result = self.sign(**env)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(list(self.assets.iterdir()), [])
                self.assertFalse(list(self.assets.parent.glob("*.app")))
                if "BLOCK" in env:
                    self.assertIn('"spctl", "--assess", "--type", "install"', self.calls.read_text())
                elif "TIMEOUT" in env:
                    self.assertIn('"notarytool", "info"', self.calls.read_text())
                    self.assertIn("공증 대기 실패", result.stderr)
                else:
                    self.assertIn('"notarytool", "log"', self.calls.read_text())
