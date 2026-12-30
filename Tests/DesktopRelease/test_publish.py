"""Exercise release uploads and Pages assembly without contacting GitHub."""
from contextlib import chdir
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from threading import Barrier
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "script/desktop"))
import package
import publish

OLD_BETA = "desktop-v0.1.0-beta.2"
PROD = "desktop-v0.1.0"
FINAL = "desktop-v0.2.0"
BETA = "desktop-v0.2.0-beta.10"
PREVIOUS = "desktop-v0.2.0-beta.9"
SIGNATURE = "a" * 86 + "=="


def feed_name(tag):
    return "preview.xml" if "-beta." in tag and tag != OLD_BETA else "appcast.xml"


def feed(tag, number):
    _, version, _ = package.parse_tag(tag)
    bundle = "beta" if tag == OLD_BETA else "prod"
    marker = "<s:channel>beta</s:channel>" if feed_name(tag) == "preview.xml" else ""
    url = f"{package.DOWNLOAD}/{tag}/{package.archive_name(tag)}"
    return f"""<rss xmlns:s="{package.NAMESPACE[1:-1]}"><channel>
        <s:bundleIdentifier>com.opqrapp.r6.{bundle}</s:bundleIdentifier><item>{marker}
        <s:version>{number}</s:version><s:shortVersionString>{version}</s:shortVersionString>
        <enclosure url="{url}" s:edSignature="signature" length="3"/>
        </item></channel></rss>""".encode()


def release(tag, uploaded=False, legacy=False):
    names = [package.archive_name(tag), "SHA256SUMS", feed_name(tag)] if uploaded else []
    if uploaded and not legacy:
        names.append(package.installer_name(tag))
        if feed_name(tag) == "preview.xml":
            names.append(package.SUMS_SIGNATURE)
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
        (package.ASSETS / package.SUMS_SIGNATURE).write_text(SIGNATURE)
        (package.ASSETS / "preview.xml").write_bytes(feed(BETA, 12))
        self.current = release(BETA)
        self.releases = [release("server-v1.0.0", True), self.current, release(PROD, True, legacy=True),
                         release(OLD_BETA, True), release(PREVIOUS, True), release("desktop-v0.3.0-beta.1")]
        self.remote = {PROD: feed(PROD, 5), OLD_BETA: feed(OLD_BETA, 4), PREVIOUS: feed(PREVIOUS, 11)}
        self.beta_files = {path.name: path.read_bytes() for path in package.ASSETS.iterdir()}
        self.run_command = self.enterContext(patch("subprocess.run"))
        self.corrupt = None
        self.enterContext(patch("publish.download", self.download))

    def download(self, tag, name, limit):
        if tag == self.current["tag_name"]:
            if name == self.corrupt:
                return b"changed"
            return (package.ASSETS / name).read_bytes()
        if tag == BETA and name != package.PREVIEW:
            return self.beta_files[name]
        self.assertEqual(name, feed_name(tag))
        return self.remote[tag]

    def test_preview_last_without_touching_old_beta_or_prod(self):
        uploads_ready = Barrier(4, timeout=5)

        def upload(args, **kwargs):
            if args[4].name != package.PREVIEW:
                uploads_ready.wait()

        self.run_command.side_effect = upload
        publish.prepare(BETA, 12, self.releases)
        uploads = [call.args[0][4].name for call in self.run_command.call_args_list]
        self.assertCountEqual(uploads[:-1], [self.name, self.installer, "SHA256SUMS", "SHA256SUMS.sig"])
        self.assertEqual(uploads[-1], "preview.xml")
        for channel, data in (("beta", self.remote[OLD_BETA]), ("prod", self.remote[PROD]),
                              ("preview", feed(BETA, 12))):
            self.assertEqual((publish.PAGES / channel / "appcast.xml").read_bytes(), data)

    def test_recover_approved_feeds_without_uploading(self):
        self.current.update(release(BETA, True))
        expected = {"prod": self.remote[PROD], "beta": self.remote[OLD_BETA], "preview": feed(BETA, 12)}
        digests = {key: hashlib.sha256(value).hexdigest() for key, value in expected.items()}
        publish.recover(self.releases, digests)
        self.run_command.assert_not_called()
        for channel, data in expected.items():
            self.assertEqual((publish.PAGES / channel / publish.FEED).read_bytes(), data)

    def stage_final(self):
        self.current.update(release(FINAL))
        self.releases.append(release(BETA, True))
        self.remote[BETA] = feed(BETA, 12)
        archive = package.ASSETS / package.archive_name(FINAL)
        installer = package.ASSETS / package.installer_name(FINAL)
        archive.write_bytes(b"zip")
        installer.write_bytes(b"pkg")
        (package.ASSETS / "SHA256SUMS").write_text(package.checksums(archive, installer))
        (package.ASSETS / "appcast.xml").write_bytes(feed(FINAL, 12))

    def test_final_promotes_both_active_feeds_and_recovery_does_not_revive_the_beta(self):
        self.stage_final()
        publish.prepare(FINAL, 12, self.releases, BETA)
        self.current.update(release(FINAL, True))
        expected = {"prod": feed(FINAL, 12), "preview": feed(FINAL, 12), "beta": self.remote[OLD_BETA]}
        for channel, data in expected.items():
            self.assertEqual((publish.PAGES / channel / "appcast.xml").read_bytes(), data)
        publish.recover(self.releases, {key: hashlib.sha256(data).hexdigest() for key, data in expected.items()})
        self.assertEqual((publish.PAGES / "preview/appcast.xml").read_bytes(), feed(FINAL, 12))

    def test_promotion_requires_same_latest_preview_and_still_advances_stable(self):
        self.stage_final()
        for source in ("", PREVIOUS, "desktop-v0.1.0-beta.1"):
            with self.subTest(source=source), self.assertRaises(SystemExit):
                publish.prepare(FINAL, 12, self.releases, source)
        for tag, data in [(BETA, feed(BETA, 11)), (BETA, feed(BETA, 13)),
                          (BETA, feed(BETA, 12).replace(b"signature", b"different")),
                          (PROD, feed(PROD, 12))]:
            with patch.dict(self.remote, {tag: data}), self.assertRaises(SystemExit):
                publish.prepare(FINAL, 12, self.releases, BETA)
        self.run_command.assert_not_called()

    def test_replaced_installer_with_matching_local_manifest_cannot_be_published(self):
        self.stage_final()
        archive = package.ASSETS / package.archive_name(FINAL)
        installer = package.ASSETS / package.installer_name(FINAL)
        installer.write_bytes(b"new")
        (package.ASSETS / package.SUMS).write_text(package.checksums(archive, installer))
        with self.assertRaisesRegex(SystemExit, "PKG"):
            publish.prepare(FINAL, 12, self.releases, BETA)
        self.run_command.assert_not_called()

    def test_fetch_requires_complete_beta_and_checks_public_download_sizes(self):
        self.stage_final()
        beta = self.releases[-1]
        for asset in beta["assets"]:
            asset["size"] = len(self.beta_files[asset["name"]])
        with patch.dict(beta, assets=beta["assets"][:-1]), self.assertRaises(SystemExit):
            publish.fetch_beta(FINAL, BETA, self.releases)
        with patch.dict(beta["assets"][0], size=2**30), self.assertRaises(SystemExit):
            publish.fetch_beta(FINAL, BETA, self.releases)
        self.assertFalse(package.BETA_ASSETS.exists())
        publish.fetch_beta(FINAL, BETA, self.releases)
        self.assertEqual({p.name: p.read_bytes() for p in package.BETA_ASSETS.iterdir()}, self.beta_files)
        self.run_command.assert_not_called()

    def test_truncated_beta_download_stops_before_signing(self):
        self.stage_final()
        with patch("publish.download", return_value=b""), self.assertRaisesRegex(SystemExit, "크기"):
            publish.fetch_beta(FINAL, BETA, self.releases)
        self.run_command.assert_not_called()

    def test_first_unified_beta_keeps_legacy_files(self):
        releases = [rel for rel in self.releases if rel["tag_name"] != PREVIOUS]
        publish.prepare(BETA, 12, releases)
        self.assertEqual((publish.PAGES / "preview/appcast.xml").read_bytes(), feed(BETA, 12))
        self.assertEqual((publish.PAGES / "beta/appcast.xml").read_bytes(), self.remote[OLD_BETA])
        self.assertEqual((publish.PAGES / "prod/appcast.xml").read_bytes(), self.remote[PROD])

    def test_old_beta_cannot_replace_the_preview_or_be_overwritten(self):
        self.remote[OLD_BETA] = feed(PREVIOUS, 11)
        with self.assertRaises(ValueError):
            publish.prepare(BETA, 12, self.releases)
        self.run_command.assert_not_called()

    def test_verify_previous_prod_key_before_signing_beta(self):
        publish.previous_prod(self.releases)
        self.assertEqual(package.PREVIOUS_PROD.read_bytes(), self.remote[PROD])
        self.run_command.side_effect = subprocess.CalledProcessError(1, "sign_update")
        with patch.dict(os.environ, {"SPARKLE_PRIVATE_KEY": "test"}, clear=True), \
                self.assertRaises(subprocess.CalledProcessError):
            package.sign(BETA, 12)
        self.run_command.assert_called_once()
        self.assertEqual(self.run_command.call_args.args[0],
                         [package.SPARKLE / "sign_update", "--ed-key-file", "-", "--verify", package.PREVIOUS_PROD])

    def test_recovery_refuses_missing_or_unapproved_channels(self):
        self.current.update(release(BETA, True))
        expected = {"prod": hashlib.sha256(self.remote[PROD]).hexdigest(),
                    "beta": hashlib.sha256(self.remote[OLD_BETA]).hexdigest(),
                    "preview": hashlib.sha256(self.remote[PREVIOUS]).hexdigest()}
        for releases in ([self.current], self.releases):
            with self.assertRaises(SystemExit):
                publish.recover(releases, expected)
        self.run_command.assert_not_called()
        self.assertFalse(publish.PAGES.exists())

    def test_retry_without_replacing_published_files(self):
        self.current.update(release(BETA, True))
        publish.prepare(BETA, 12, self.releases)
        self.run_command.assert_not_called()
        self.corrupt = "preview.xml"
        with self.assertRaisesRegex(SystemExit, "공개 다운로드"):
            publish.prepare(BETA, 12, self.releases)
        self.run_command.assert_not_called()

    def test_bad_download_blocks_feed(self):
        self.corrupt = self.name
        with self.assertRaisesRegex(SystemExit, "공개 다운로드"):
            publish.prepare(BETA, 12, self.releases)
        self.assertNotIn("preview.xml", [call.args[0][4].name for call in self.run_command.call_args_list])
        self.assertFalse(publish.PAGES.exists())

    def test_bad_installer_download_blocks_feed(self):
        self.corrupt = self.installer
        with self.assertRaisesRegex(SystemExit, "공개 다운로드"):
            publish.prepare(BETA, 12, self.releases)
        self.assertNotIn("preview.xml", [call.args[0][4].name for call in self.run_command.call_args_list])
        self.assertFalse(publish.PAGES.exists())

    def test_failed_manifest_signature_upload_blocks_feed(self):
        def upload(args, **kwargs):
            if args[4].name == package.SUMS_SIGNATURE:
                raise subprocess.CalledProcessError(1, args)

        self.run_command.side_effect = upload
        with self.assertRaises(subprocess.CalledProcessError):
            publish.prepare(BETA, 12, self.releases)
        self.assertNotIn(package.PREVIEW, [call.args[0][4].name for call in self.run_command.call_args_list])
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
        (package.ASSETS / "preview.xml").unlink()
        (package.ASSETS / "SHA256SUMS").unlink()

        def run(command, **kwargs):
            if command[0] == "ditto":
                self.assertEqual(command[-2], package.RELEASE / "PadoPado.app")
                command[-1].write_bytes(b"zip")
            elif command[0].name == "generate_appcast":
                self.assertEqual(command[3:5], ["--channel", "beta"])
                directory = Path(command[-1])
                self.assertEqual({path.suffix for path in directory.iterdir()}, {".zip", ".html"})
                (directory / "appcast.xml").write_bytes(feed(BETA, 12))
            elif "-p" in command:
                return subprocess.CompletedProcess(command, 0, stdout=SIGNATURE + "\n")
            return subprocess.CompletedProcess(command, 0)

        self.run_command.side_effect = run
        with patch.dict(os.environ, {"SPARKLE_PRIVATE_KEY": "test"}, clear=True), \
                patch("package.verify_archive") as verify_archive:
            package.sign(BETA, 12)
        verify_archive.assert_called_once()
        self.assertEqual((package.ASSETS / "SHA256SUMS").read_text(), self.manifest)
        self.assertEqual((package.ASSETS / self.name).read_bytes(), b"zip")
        self.assertEqual((package.ASSETS / "preview.xml").read_bytes(), feed(BETA, 12))
        self.assertEqual((package.ASSETS / package.SUMS_SIGNATURE).read_text().strip(), SIGNATURE)

    def test_staple_failure_stops_signing_before_sparkle(self):
        (package.ASSETS / self.name).unlink()

        def run(command, **kwargs):
            self.assertTrue(kwargs["check"])
            if command[:3] == ["xcrun", "stapler", "validate"]:
                self.assertEqual(command[-1].name, "PadoPado.app")
                raise subprocess.CalledProcessError(1, command)

        self.run_command.side_effect = run
        with patch.dict(os.environ, {"SPARKLE_PRIVATE_KEY": "test"}, clear=True), \
                self.assertRaises(subprocess.CalledProcessError):
            package.sign(BETA, 12)
        tools = [call.args[0][0] for call in self.run_command.call_args_list]
        self.assertEqual(tools, ["ditto", "ditto", "codesign", "xcrun"])
        self.assertFalse((package.ASSETS / self.name).exists())

    def test_reject_older_version_or_build(self):
        for tag, number in [("desktop-v0.2.0-beta.11", 9), (PREVIOUS, 12), (PREVIOUS, 15),
                            (FINAL, 11), (PROD, 12)]:
            with self.subTest(tag=tag, number=number), patch.dict(self.remote, {tag: feed(tag, number)}), \
                    self.assertRaisesRegex(SystemExit, "버전과 빌드"):
                publish.prepare(BETA, 12, [*self.releases, release(tag, True)])
        self.run_command.assert_not_called()

    def test_wrong_channel_missing_signature_or_mismatched_asset(self):
        marker = b"<s:channel>beta</s:channel>"
        for wrong in [feed(PROD, 12), feed(BETA, 12).replace(b"s:edSignature", b"invalid"),
                      feed(BETA, 12).replace(marker, b""), feed(BETA, 12).replace(marker, marker * 2),
                      feed(BETA, 12).replace(b"opqrapp", b"other")]:
            with self.assertRaises(ValueError):
                package.check_feed(wrong, BETA, 3)
        with self.assertRaises(ValueError):
            package.check_feed(feed(PROD, 12).replace(b"<item>", b"<item>" + marker), PROD, 3)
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
