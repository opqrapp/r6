"""Exercise attachment backup and restore without boto3 or network credentials."""
from base64 import b64encode
import hashlib
from io import BytesIO
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import assets

FIRST, SECOND, THIRD = [f"A0000000-0000-4000-8000-{i:012}" for i in range(3)]
PREFIX = "r6/test"


def digest(body):
    return hashlib.sha256(body).hexdigest()


def key(space, body):
    return f"{PREFIX}/assets/{space}/{digest(body)}"


class FakeS3:
    exceptions = SimpleNamespace(NoSuchKey=KeyError)

    def __init__(self):
        self.objects = {}
        self.puts = []
        self.listings = []
        self.meta = SimpleNamespace(events=self)
        self.events = {}

    def register(self, event, handler):
        self.events[event] = handler

    def unregister(self, event, handler):
        if self.events.pop(event) != handler:
            raise AssertionError("unexpected event handler")

    def get_paginator(self, name):
        if name != "list_objects_v2":
            raise AssertionError(name)
        return self

    def paginate(self, *, Bucket, Prefix):
        self.listings.append((Bucket, Prefix))
        yield {}
        for name in sorted(self.objects):
            if name.startswith(Prefix):
                yield {"Contents": [{"Key": name, "Size": len(self.objects[name])}]}

    def put_object(self, *, Bucket, Key, Body, ContentLength=None, ContentMD5=None):
        request = {"headers": {}}
        if event := self.events.get("before-call.s3.PutObject"):
            event(params=request)
        if isinstance(Body, bytes):
            data = Body
        else:
            if request["headers"].get("If-None-Match") != "*":
                raise AssertionError("unconditional asset PUT")
            data = Body.read()
            md5 = hashlib.md5(data, usedforsecurity=False)
            if ContentLength != len(data) or b64encode(md5.digest()).decode() != ContentMD5:
                raise AssertionError("invalid PUT checksum or length")
        if Key in self.objects and request["headers"].get("If-None-Match") == "*":
            raise FileExistsError(Key)
        self.puts.append(Key)
        self.objects[Key] = data

    def get_object(self, *, Bucket, Key):
        data = self.objects[Key]
        return {"Body": BytesIO(data), "ContentLength": len(data)}


class Attachments(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.v2 = self.root / "v2"
        self.target = self.root / "restored"
        self.s3 = FakeS3()
        self.args = (self.s3, "bucket", PREFIX)

    def add(self, space, body):
        folder = self.v2 / space / "assets"
        folder.mkdir(parents=True, exist_ok=True)
        path = folder / digest(body)
        path.write_bytes(body)
        return path

    def backup(self):
        return assets.backup(*self.args, self.v2)

    def restore(self):
        return assets.restore(*self.args, self.target)

    def test_incremental_paginated_and_verified_restore(self):
        large = b"a" * ((1 << 20) + 1)
        empty = self.add(FIRST, b"")
        self.add(SECOND, large)
        self.add(SECOND, b"")
        self.s3.objects["other/assets/file"] = b"ignore"
        self.assertEqual(self.backup(), 3)
        with patch.object(assets, "_verify", side_effect=AssertionError("read existing asset")):
            self.assertEqual(self.backup(), 0)
        empty.unlink()
        self.add(FIRST, b"new")
        self.assertEqual(self.backup(), 1)
        self.assertEqual(self.s3.puts[-1], key(FIRST, b"new"))
        self.assertEqual(len(self.s3.puts), 4)
        self.assertEqual(self.s3.listings, [("bucket", PREFIX + "/assets/")] * 3)
        self.assertFalse(self.s3.events)

        (self.target / FIRST).mkdir(parents=True)
        db = self.target / FIRST / "workspace.sqlite"
        db.write_bytes(b"sqlite")
        self.assertEqual(self.restore(), 4)
        self.assertEqual(db.read_bytes(), b"sqlite")
        for space, body in ((FIRST, b""), (FIRST, b"new"), (SECOND, large), (SECOND, b"")):
            path = self.target / space / "assets" / digest(body)
            self.assertEqual(path.read_bytes(), body)
            self.assertEqual(path.stat().st_mode & 0o077, 0)
        with self.assertRaises(FileExistsError):
            self.restore()

    def test_private_scopes_stay_separate_across_incremental_backup_and_restore(self):
        body = b"private"
        name = digest(body)
        scopes = [digest(b"user"), digest(b"other")]
        for space in (FIRST, SECOND):
            for scope in scopes:
                folder = self.v2 / space / "private-assets" / scope
                folder.mkdir(parents=True)
                (folder / name).write_bytes(body)
        (folder.parent / digest(b"link")).symlink_to(folder)
        (folder / ".upload-test").write_bytes(b"temporary")
        self.assertEqual(self.backup(), 4)
        self.assertEqual(self.backup(), 0)
        self.assertEqual(self.restore(), 4)
        for space in (FIRST, SECOND):
            self.assertFalse((self.target / space / "assets").exists())
            for scope in scopes:
                self.assertIn(f"{PREFIX}/private-assets/{space}/{scope}/{name}", self.s3.objects)
                self.assertEqual((self.target / space / "private-assets" / scope / name).read_bytes(), body)

    def test_private_restore_rejects_unscoped_keys_and_existing_symlinks(self):
        name = digest(b"data")
        root = f"{PREFIX}/private-assets/{FIRST}"
        for suffix in (name, f"../{name}", f"{name}/{name}/extra"):
            self.s3.objects = {f"{root}/{suffix}": b"data"}
            with self.assertRaises(ValueError):
                self.restore()
        self.s3.objects = {f"{root}/{name}/{name}": b"data"}
        (self.target / FIRST).mkdir()
        (self.target / FIRST / "private-assets").symlink_to(self.root)
        with self.assertRaises(FileExistsError):
            self.restore()
        self.assertFalse((self.root / name).exists())

    def test_ignore_temporary_legacy_unknown_and_links(self):
        original = self.add(FIRST, b"good")
        folder = original.parent
        (folder / ".upload-123").write_bytes(b"temporary")
        (folder / "notes").write_bytes(b"other")
        (folder / digest(b"dir")).mkdir()
        (folder / digest(b"link")).symlink_to(original)
        (self.v2 / SECOND).symlink_to(folder.parent)
        (self.v2 / THIRD).mkdir()
        (self.v2 / THIRD / "assets").symlink_to(folder)
        self.add("invalid", b"other")
        self.add("legacy/" + FIRST, b"legacy")
        self.assertEqual(self.backup(), 1)
        self.assertEqual(self.s3.objects, {key(FIRST, b"good"): b"good"})

    def test_bad_local_asset_or_remote_size_never_overwrites(self):
        path = self.add(FIRST, b"good")
        path.write_bytes(b"evil")
        with self.assertRaises(ValueError):
            self.backup()
        self.assertFalse(self.s3.puts)
        self.assertFalse(self.s3.events)
        path.write_bytes(b"good")
        self.s3.objects[key(FIRST, b"good")] = b"short"
        with self.assertRaises(ValueError):
            self.backup()
        self.assertFalse(self.s3.puts)
        self.assertFalse(self.s3.events)

    def test_failed_put_can_retry_and_never_clobbers_a_racing_upload(self):
        self.add(FIRST, b"new")
        with patch.object(self.s3, "put_object", side_effect=TimeoutError):
            with self.assertRaises(TimeoutError):
                self.backup()
        self.assertFalse(self.s3.events)
        self.assertEqual(self.backup(), 1)
        with patch.object(self.s3, "paginate", return_value=()):
            with self.assertRaises(FileExistsError):
                self.backup()
        self.assertEqual(len(self.s3.puts), 1)

    def test_restore_checks_hash_and_size_before_exposing_any_bytes(self):
        self.s3.objects[key(FIRST, b"good")] = b"evil"
        for content in (b"evil", b"extra", b"cut"):
            self.target = self.root / content.decode()
            response = {"ContentLength": 4, "Body": BytesIO(content)}
            with patch.object(self.s3, "get_object", return_value=response):
                with self.assertRaises(ValueError):
                    self.restore()
            self.assertTrue(response["Body"].closed)
            self.assertFalse(list((self.target / FIRST / "assets").iterdir()))

    def test_reject_untrusted_keys_sizes_and_destination_symlinks(self):
        for suffix in (f"../{digest(b'')}", f"{FIRST}/../outside", f"{FIRST}/bad", "other"):
            self.s3.objects = {f"{PREFIX}/assets/{suffix}": b""}
            with self.assertRaises(ValueError):
                self.restore()
        self.s3.objects = {key(FIRST, b"good"): b"good"}
        with patch.object(assets, "MAX_ASSET", 3):
            with self.assertRaises(ValueError):
                self.restore()
            self.add(FIRST, b"good")
            self.s3.objects.clear()
            with self.assertRaises(ValueError):
                self.backup()
        self.s3.objects = {key(FIRST, b"good"): b"good"}
        (self.target / FIRST).symlink_to(self.v2)
        with self.assertRaises(ValueError):
            self.restore()
        self.assertFalse((self.v2 / "assets").exists())


if __name__ == "__main__":
    unittest.main()
