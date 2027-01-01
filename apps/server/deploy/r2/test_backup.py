"""Exercise VM provisioning and publication boundaries with disposable credentials."""
from contextlib import closing, redirect_stdout
import fcntl
from io import StringIO
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import backup
import configure
from test_assets import FakeS3, FIRST, SECOND, digest


class Backup(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        self.out = self.enterContext(redirect_stdout(StringIO()))
        self.env = self.root / "r2.env"
        with (patch.object(sys.stdin, "isatty", return_value=True),
              patch("builtins.input", return_value="a" * 32),
              patch("getpass.getpass", side_effect=["b" * 32, "c" * 64])):
            configure.configure("beta", self.env)
        self.values = dict(line.split("=", 1) for line in self.env.read_text().splitlines())
        self.enterContext(patch.dict(os.environ, self.values, clear=True))
        self.prefix = self.values["R6_BACKUP_PREFIX"]
        self.index = self.prefix + "/inventory.json"

    def test_configuration_preserves_prefix_and_rejects_cross_channel_or_unsafe_values(self):
        self.assertEqual(self.env.stat().st_mode & 0o777, 0o600)
        self.assertNotIn("b" * 32, self.out.getvalue())
        self.assertNotIn("c" * 64, self.out.getvalue())
        self.assertEqual(self.values["R2_BACKUP_BUCKET"], "r6-beta-backups")
        configure.configure("beta", self.env)
        self.assertIn(self.prefix, self.env.read_text())
        with self.assertRaises(ValueError):
            configure.configure("prod", self.env)
        for name, bad in (("R2_ENDPOINT", "https://bad.example.invalid"),
                          ("R6_BACKUP_PREFIX", "r6/beta-../prod"), ("AWS_ACCESS_KEY_ID", "bad\nline")):
            with self.assertRaises(ValueError):
                configure.validate({**self.values, name: bad}, "beta")
        self.env.chmod(0o644)
        with self.assertRaises(ValueError):
            configure.configure("beta", self.env)

    def prepare(self):
        (self.root / ".channel").write_text("beta")
        self.s3 = FakeS3()
        self.enterContext(patch.object(backup, "DATA", self.root))
        self.enterContext(patch.object(backup, "STATE", self.root))
        self.enterContext(patch.object(backup, "client", return_value=self.s3))
        self.catalog = self.root / "v2/catalog.sqlite"
        self.catalog.parent.mkdir()
        with closing(sqlite3.connect(self.catalog)) as db:
            db.executescript("CREATE TABLE workspaces(id); CREATE TABLE legacy_bindings(legacy_id,workspace_id);")
            db.executemany("INSERT INTO workspaces VALUES(?)", [(FIRST,), (SECOND,)])
            db.commit()
        folder = self.root / "v2" / FIRST
        (folder / "assets").mkdir(parents=True)
        self.asset = folder / "assets" / digest(b"example")
        self.asset.write_bytes(b"example")
        self.space = folder / "workspace.sqlite"
        with closing(sqlite3.connect(self.space)) as db:
            db.executescript("CREATE TABLE events(seq); INSERT INTO events VALUES(1); CREATE TABLE assets(hash,size);")
            db.execute("INSERT INTO assets VALUES(?,7)", (self.asset.name,))
            db.commit()
        self.args = SimpleNamespace(action="backup")

    def test_move_between_syncs_preserves_previous_checkpoint_until_retry(self):
        self.prepare()
        source = self.root / "v2" / SECOND / "workspace.sqlite"
        source.parent.mkdir()
        with closing(sqlite3.connect(source)) as db:
            db.executescript("""CREATE TABLE assets(hash,size); CREATE TABLE events(seq);
                INSERT INTO events VALUES(1);""")
        with patch.object(backup, "sync", return_value=7):
            backup.run(self.args)
        previous = self.s3.objects[self.index]

        def sync(path):
            if path == source:  # The destination's TXID is already fixed.
                for database, result in ((self.space, b"{}"), (source, None)):
                    with closing(sqlite3.connect(database)) as db, db:
                        db.execute("CREATE TABLE transfer_receipts(id TEXT PRIMARY KEY,digest TEXT,result BLOB)")
                        db.execute("INSERT INTO transfer_receipts VALUES(?,?,?)", (FIRST, digest(b"move"), result))
            return 8

        with patch.object(backup, "sync", side_effect=sync), self.assertRaises(ValueError):
            backup.run(self.args)
        self.assertEqual(self.s3.objects[self.index], previous)
        with patch.object(backup, "sync", return_value=9):
            backup.run(self.args)
        self.assertEqual(json.loads(self.s3.objects[self.index])["txids"][SECOND], 9)

    def test_publish_only_after_sync_and_upload(self):
        self.prepare()
        with patch.object(backup, "sync", side_effect=[7, 8]) as sync:
            backup.run(self.args)
        self.assertEqual([call.args[0] for call in sync.call_args_list], [self.catalog, self.space])
        self.assertEqual(self.s3.puts, [f"{self.prefix}/assets/{FIRST}/{self.asset.name}", self.index])
        self.assertEqual(json.loads(self.s3.objects[self.index]),
                         {"channel": "beta", "workspaces": {FIRST: 1, SECOND: 0},
                          "txids": {"catalog": 7, FIRST: 8}})
        with patch.object(backup, "sync", return_value=9):
            self.asset.write_bytes(b"too long")
            with self.assertRaises(ValueError):
                backup.run(self.args)
        self.assertEqual(self.s3.puts.count(self.index), 1)

    def test_private_manifest_requires_its_own_original_before_publish(self):
        self.prepare()
        scope = digest(f"{SECOND}\0{FIRST}\0{SECOND}".encode())
        path = self.space.parent / "private-assets" / scope / self.asset.name
        entry = {"bytes": "@private-v1", "asset": {"hash": self.asset.name, "size": 7}}
        with closing(sqlite3.connect(self.space)) as db, db:
            db.execute("CREATE TABLE private_tabs(workspace,author,id,data)")
            db.execute("INSERT INTO private_tabs VALUES(?,?,?,?)",
                       (SECOND, FIRST, SECOND, json.dumps({"files": [entry]}).encode()))
        with patch.object(backup, "sync", return_value=9):
            with self.assertRaises(ValueError):
                backup.run(self.args)
            self.assertNotIn(self.index, self.s3.objects)
            path.parent.mkdir(parents=True)
            path.write_bytes(b"example")
            backup.run(self.args)
            self.assertEqual(self.s3.puts[-2:], [
                f"{self.prefix}/private-assets/{FIRST}/{scope}/{path.name}", self.index])
            path.write_bytes(b"short")
            with self.assertRaises(ValueError):
                backup.run(self.args)
        self.assertEqual(self.s3.puts.count(self.index), 1)

    def test_preserve_last_checkpoint_when_an_original_or_workspace_disappears(self):
        self.prepare()
        with patch.object(backup, "sync", return_value=9):
            backup.run(self.args)
            backup.run(self.args)
            self.asset.unlink()
            with self.assertRaises(FileNotFoundError):
                backup.run(self.args)
            self.space.unlink()
            with self.assertRaises(ValueError):
                backup.run(self.args)
        self.assertEqual(self.s3.puts.count(self.index), 1)

    def test_unchanged_document_does_not_hide_rollback_of_comments(self):
        self.prepare()
        with closing(sqlite3.connect(self.space)) as db, db:
            db.executescript("CREATE TABLE comment_events(seq); INSERT INTO comment_events VALUES(3);")
        with patch.object(backup, "sync", return_value=9):
            backup.run(self.args)
        self.assertEqual(json.loads(self.s3.objects[self.index])["comments"], {FIRST: 3})
        with closing(sqlite3.connect(self.space)) as db, db:
            db.execute("DELETE FROM comment_events")
        with patch.object(backup, "sync", return_value=10), self.assertRaises(ValueError):
            backup.run(self.args)
        self.assertEqual(self.s3.puts.count(self.index), 1)

    def test_sync_retries_only_a_database_pending_discovery(self):
        pending = subprocess.CalledProcessError(1, "sync", stderr=b"sync failed: database not found")
        result = {"db_path": str(self.root), "txid": 7, "replica_txid": 7}
        with (patch.object(subprocess, "run", side_effect=[pending, SimpleNamespace(stdout=json.dumps(result))]),
              patch.object(backup.time, "sleep") as sleep):
            self.assertEqual(backup.sync(self.root), 7)
            sleep.assert_called_once()

    def test_failed_sync_still_copies_attachments_and_preserves_previous_index(self):
        self.prepare()
        self.s3.objects[self.index] = b"old"
        with patch.object(subprocess, "run", side_effect=subprocess.TimeoutExpired("sync", 120)):
            with self.assertRaises(subprocess.TimeoutExpired):
                backup.run(self.args)
        self.assertEqual(len(self.s3.puts), 1)
        self.assertEqual(self.s3.objects[self.index], b"old")

    def test_sync_needs_positive_matching_txid(self):
        for local, remote in [(7, 6), (0, 0), (1, 1)]:
            result = {"db_path": str(self.root), "txid": local, "replica_txid": remote}
            with patch.object(subprocess, "run", return_value=SimpleNamespace(stdout=json.dumps(result))):
                if remote == 1:
                    self.assertEqual(backup.sync(self.root), 1)
                else:
                    with self.assertRaises(ValueError):
                        backup.sync(self.root)

    def test_archive_ownership_channel_and_live_restore_guard(self):
        self.prepare()
        lock = os.open(self.root, os.O_RDONLY | os.O_DIRECTORY)
        self.addCleanup(os.close, lock)
        fcntl.flock(lock, fcntl.LOCK_EX)
        with self.assertRaises(BlockingIOError):
            backup.run(self.args)
        (self.root / ".channel").write_text("prod")
        with self.assertRaises(ValueError):
            backup.run(self.args)
        with self.assertRaises(ValueError):
            backup.run(SimpleNamespace(action="restore", channel="beta", target=self.root / "v2/new"))
        self.assertFalse(self.s3.puts)


if __name__ == "__main__":
    unittest.main()
