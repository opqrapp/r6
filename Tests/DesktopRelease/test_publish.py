"""Exercise release uploads and Pages assembly without contacting GitHub."""
from contextlib import chdir
import hashlib
import json
import os
from pathlib import Path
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


def release(tag, uploaded=False):
    names = [package.archive_name(tag), "SHA256SUMS", "appcast.xml"] if uploaded else []
    return {"tag_name": tag, "draft": False, "prerelease": "-beta." in tag,
            "assets": [{"name": name, "state": "uploaded", "size": 3} for name in names]}


class Publish(unittest.TestCase):
    def setUp(self):
        self.enterContext(chdir(self.enterContext(tempfile.TemporaryDirectory())))
        package.ASSETS.mkdir(parents=True)
        self.name = package.archive_name(BETA)
        (package.ASSETS / self.name).write_bytes(b"zip")
        digest = hashlib.sha256(b"zip").hexdigest()
        (package.ASSETS / "SHA256SUMS").write_text(f"{digest}  {self.name}\n")
        (package.ASSETS / "appcast.xml").write_bytes(feed(BETA, 12))
        self.current = release(BETA)
        self.releases = [release("server-v1.0.0", True), self.current, release(PROD, True),
                         release(PREVIOUS, True), release("desktop-v0.3.0-beta.1")]
        self.remote = {PROD: feed(PROD, 5), PREVIOUS: feed(PREVIOUS, 11)}
        self.upload = self.enterContext(patch("publish.subprocess.run"))
        self.enterContext(patch("publish.download", self.download))

    def download(self, tag, name, limit):
        if tag == BETA:
            return (package.ASSETS / name).read_bytes()
        self.assertEqual(name, "appcast.xml")
        return self.remote[tag]

    def test_feed_last_and_keep_existing_channel(self):
        publish.prepare(BETA, 12, self.releases)
        uploads = [call.args[0][4].name for call in self.upload.call_args_list]
        self.assertEqual(uploads, [self.name, "SHA256SUMS", "appcast.xml"])
        for channel, data in (("beta", feed(BETA, 12)), ("prod", self.remote[PROD])):
            self.assertEqual((publish.PAGES / channel / "appcast.xml").read_bytes(), data)

    def test_retry_without_replacing_published_files(self):
        self.current.update(release(BETA, True))
        publish.prepare(BETA, 12, self.releases)
        self.upload.assert_not_called()
        with patch("publish.download", return_value=b"changed"), self.assertRaises(SystemExit):
            publish.prepare(BETA, 12, [self.current])
        self.upload.assert_not_called()

    def test_bad_download_blocks_feed(self):
        with patch("publish.download", return_value=b"bad"), self.assertRaises(SystemExit):
            publish.prepare(BETA, 12, [self.current])
        self.assertEqual(self.upload.call_count, 1)
        self.assertFalse(publish.PAGES.exists())

    def test_reject_older_version_or_build(self):
        for tag, number in [("desktop-v0.2.0-beta.11", 9), (PREVIOUS, 12), (PREVIOUS, 15)]:
            self.remote[tag] = feed(tag, number)
            with self.subTest(tag=tag, number=number), self.assertRaises(SystemExit):
                publish.prepare(BETA, 12, [self.current, release(tag, True)])
        self.upload.assert_not_called()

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
        self.upload.assert_not_called()

    def test_notes_are_plain_text(self):
        Path("event").write_text(json.dumps({"release": {"body": "<img src=x>\nA & B"}}))
        with patch.dict(os.environ, GITHUB_EVENT_PATH="event"):
            self.assertIn("&lt;img src=x&gt;<br>A &amp; B", package.release_notes(BETA))
