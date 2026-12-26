"""Exercise release uploads and Pages assembly without contacting GitHub."""
from contextlib import chdir
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "script/desktop"))
import package
import publish

PROD = "desktop-v0.1.0"
BETA = "desktop-v0.2.0-beta.10"
PREVIOUS = "desktop-v0.2.0-beta.9"


def feed(tag, number):
    channel, version, _ = package.parse_tag(tag)
    url = f"{package.DOWNLOAD}/{tag}/{package.archive_name(tag)}"
    return f"""<rss xmlns:s="{package.NAMESPACE[1:-1]}"><channel>
        <s:bundleIdentifier>com.opqrapp.r6.{channel}</s:bundleIdentifier><item>
        <s:version>{number}</s:version><s:shortVersionString>{version}</s:shortVersionString>
        <enclosure url="{url}" s:edSignature="signature" length="3"/>
        </item></channel></rss>""".encode()


def release(tag, uploaded=False, legacy=False):
    names = [package.archive_name(tag), "SHA256SUMS", "appcast.xml"] if uploaded else []
    if uploaded and not legacy:
        names.append(package.installer_name(tag))
    return {"tag_name": tag, "draft": False, "prerelease": "-beta." in tag,
            "assets": [{"name": name, "state": "uploaded", "size": 3} for name in names]}


class Publish(unittest.TestCase):
    def setUp(self):
        self.enterContext(chdir(self.enterContext(tempfile.TemporaryDirectory())))
        package.ASSETS.mkdir(parents=True)
        self.name = package.archive_name(BETA)
        self.installer = "r6-0.2.0-beta.10-macos-arm64.pkg"
        (package.ASSETS / self.name).write_bytes(b"zip")
        (package.ASSETS / self.installer).write_bytes(b"pkg")
        self.manifest = (f"{hashlib.sha256(b'zip').hexdigest()}  {self.name}\n"
                         f"{hashlib.sha256(b'pkg').hexdigest()}  {self.installer}\n")
        (package.ASSETS / "SHA256SUMS").write_text(self.manifest)
        (package.ASSETS / "appcast.xml").write_bytes(feed(BETA, 12))
        self.current = release(BETA)
        self.releases = [release("server-v1.0.0", True), self.current, release(PROD, True, legacy=True),
                         release(PREVIOUS, True), release("desktop-v0.3.0-beta.1")]
        self.remote = {PROD: feed(PROD, 5), PREVIOUS: feed(PREVIOUS, 11)}
        self.run_command = self.enterContext(patch("subprocess.run"))
        self.enterContext(patch("publish.download", self.download))

    def download(self, tag, name, limit):
        if tag == BETA:
            return (package.ASSETS / name).read_bytes()
        self.assertEqual(name, "appcast.xml")
        return self.remote[tag]

    def test_feed_last_and_keep_existing_channel(self):
        publish.prepare(BETA, 12, self.releases)
        uploads = [call.args[0][4].name for call in self.run_command.call_args_list]
        self.assertEqual(uploads, [self.name, self.installer, "SHA256SUMS", "appcast.xml"])
        for channel, data in (("beta", feed(BETA, 12)), ("prod", self.remote[PROD])):
            self.assertEqual((publish.PAGES / channel / "appcast.xml").read_bytes(), data)

    def test_recover_approved_feeds_without_uploading(self):
        self.current.update(release(BETA, True))
        expected = {"prod": self.remote[PROD], "beta": feed(BETA, 12)}
        digests = {key: hashlib.sha256(value).hexdigest() for key, value in expected.items()}
        publish.recover(self.releases, digests)
        self.run_command.assert_not_called()
        for channel, data in expected.items():
            self.assertEqual((publish.PAGES / channel / publish.FEED).read_bytes(), data)

    def test_recovery_refuses_missing_or_unapproved_channels(self):
        self.current.update(release(BETA, True))
        expected = {"prod": hashlib.sha256(self.remote[PROD]).hexdigest(),
                    "beta": hashlib.sha256(self.remote[PREVIOUS]).hexdigest()}
        for releases in ([self.current], self.releases):
            with self.assertRaises(SystemExit):
                publish.recover(releases, expected)
        self.run_command.assert_not_called()
        self.assertFalse(publish.PAGES.exists())

    def test_retry_without_replacing_published_files(self):
        self.current.update(release(BETA, True))
        publish.prepare(BETA, 12, self.releases)
        self.run_command.assert_not_called()
        with patch("publish.download", return_value=b"changed"), self.assertRaises(SystemExit):
            publish.prepare(BETA, 12, [self.current])
        self.run_command.assert_not_called()

    def test_bad_download_blocks_feed(self):
        with patch("publish.download", return_value=b"bad"), self.assertRaises(SystemExit):
            publish.prepare(BETA, 12, [self.current])
        self.assertEqual(self.run_command.call_count, 1)
        self.assertFalse(publish.PAGES.exists())

    def test_bad_installer_download_blocks_feed(self):
        with patch("publish.download", side_effect=[b"zip", b"bad"]), self.assertRaises(SystemExit):
            publish.prepare(BETA, 12, [self.current])
        self.assertEqual(self.run_command.call_count, 2)
        self.assertFalse(publish.PAGES.exists())

    def test_missing_empty_or_changed_installer_blocks_upload(self):
        installer = package.ASSETS / self.installer
        for data in (None, b"", b"bad"):
            if data is None:
                installer.unlink()
            else:
                installer.write_bytes(data)
            with self.subTest(data=data), self.assertRaises(SystemExit):
                publish.prepare(BETA, 12, self.releases)
        self.run_command.assert_not_called()

    def test_archive_is_rebuilt_and_installer_excluded_from_sparkle(self):
        (package.ASSETS / self.name).write_bytes(b"old")
        (package.ASSETS / "appcast.xml").unlink()
        (package.ASSETS / "SHA256SUMS").unlink()

        def run(command, **kwargs):
            if command[0] == "ditto":
                self.assertEqual(command[-2], package.RELEASE / "r6 Beta.app")
                command[-1].write_bytes(b"zip")
            elif command[0].name == "generate_appcast":
                directory = Path(command[-1])
                self.assertEqual({path.suffix for path in directory.iterdir()}, {".zip", ".html"})
                (directory / "appcast.xml").write_bytes(feed(BETA, 12))

        self.run_command.side_effect = run
        with patch.dict(os.environ, {"SPARKLE_PRIVATE_KEY": "test"}, clear=True), \
                patch("package.verify_archive") as verify_archive:
            package.sign(BETA, 12)
        verify_archive.assert_called_once()
        self.assertEqual((package.ASSETS / "SHA256SUMS").read_text(), self.manifest)
        self.assertEqual((package.ASSETS / self.name).read_bytes(), b"zip")
        self.assertEqual((package.ASSETS / "appcast.xml").read_bytes(), feed(BETA, 12))

    def test_staple_failure_stops_signing_before_sparkle(self):
        def run(command, **kwargs):
            self.assertTrue(kwargs["check"])
            if command[:3] == ["xcrun", "stapler", "validate"]:
                self.assertEqual(command[-1].name, "r6.app")
                raise subprocess.CalledProcessError(1, command)

        self.run_command.side_effect = run
        with patch.dict(os.environ, {"SPARKLE_PRIVATE_KEY": "test"}, clear=True), \
                self.assertRaises(subprocess.CalledProcessError):
            package.sign(PROD, 12)
        tools = [call.args[0][0] for call in self.run_command.call_args_list]
        self.assertEqual(tools, ["ditto", "ditto", "codesign", "xcrun"])
        self.assertFalse((package.ASSETS / package.archive_name(PROD)).exists())

    def test_reject_older_version_or_build(self):
        for tag, number in [("desktop-v0.2.0-beta.11", 9), (PREVIOUS, 12), (PREVIOUS, 15)]:
            self.remote[tag] = feed(tag, number)
            with self.subTest(tag=tag, number=number), self.assertRaises(SystemExit):
                publish.prepare(BETA, 12, [self.current, release(tag, True)])
        self.run_command.assert_not_called()

    def test_wrong_channel_missing_signature_or_mismatched_asset(self):
        for wrong in [feed(PROD, 12), feed(BETA, 12).replace(b"s:edSignature", b"invalid"),
                      feed(BETA, 12).replace(b"opqrapp", b"other")]:
            with self.assertRaises(ValueError):
                package.check_feed(wrong, BETA, 3)
        with self.assertRaises(ValueError):
            package.check_feed(feed(BETA, 12), BETA, 4)
        (package.ASSETS / self.name).write_bytes(b"bad")
        with self.assertRaises(SystemExit):
            publish.prepare(BETA, 12, self.releases)
        self.run_command.assert_not_called()

    def test_notes_are_plain_text(self):
        Path("event").write_text(json.dumps({"release": {"body": "<img src=x>\nA & B"}}))
        with patch.dict(os.environ, GITHUB_EVENT_PATH="event"):
            self.assertIn("&lt;img src=x&gt;<br>A &amp; B", package.release_notes(BETA))
