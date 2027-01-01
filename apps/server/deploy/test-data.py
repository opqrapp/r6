"""Exercise the actual offline tool on isolated SQLite and archive fixtures."""
from contextlib import closing
import fcntl
import hashlib
import json
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tarfile
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
USER, ORG, SPACE, OTHER = [f"00000000-0000-4000-8000-{number:012}" for number in range(4)]
ASSET = hashlib.sha256(b"asset").hexdigest()


class Migration(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.data = self.root / "data"
        self.data.mkdir()
        (self.data / ".writer.lock").touch()
        original = self.data / SPACE
        (original / "assets").mkdir(parents=True)
        (original / "assets" / ASSET).write_bytes(b"asset")
        db = sqlite3.connect(original / "workspace.sqlite")
        with db:
            db.executescript("""CREATE TABLE events(seq, operation, digest, payload);
                CREATE TABLE assets(hash, size);
                CREATE TABLE rows(id);
                INSERT INTO rows VALUES(1);""")
            raw = json.dumps({"workspace": SPACE, "seed": True, "operation": OTHER})
            db.execute("INSERT INTO events VALUES(1,?,?,?)", (OTHER, hashlib.sha256(raw.encode()).hexdigest(), raw))
            db.execute("INSERT INTO assets VALUES(?,5)", (ASSET,))
        db.close()
        self.backup()
        self.tool("prepare", self.archive)
        self.source = self.data / "legacy" / SPACE
        self.v2 = self.data / "v2"
        self.v2.mkdir()
        self.destination = self.v2 / SPACE
        self.catalog = self.v2 / "catalog.sqlite"
        db = sqlite3.connect(self.catalog)
        with db:
            db.executescript((HERE.parent / "internal/catalog/schema.sql").read_text())
            db.execute("INSERT INTO users VALUES(?, 'test', '')", (USER,))
            db.execute("INSERT INTO organizations VALUES(?, 'test', ?)", (ORG, USER))
            db.execute("INSERT INTO memberships VALUES(?, ?, 'admin')", (USER, ORG))
            db.execute("INSERT INTO sessions VALUES(?,?,8888888888,NULL)", (bytes(32), USER))
        db.close()
        self.mapping = ("import", SPACE, USER, ORG, "내 공간")

    def backup(self):
        self.archive = self.root / "archive.tar.gz"
        with tarfile.open(self.archive, "w:gz") as tar:
            tar.add(self.data, arcname=".")

    def tool(self, *args, success=True, channel="beta", root=None):
        command = [sys.executable, "-I", HERE / "r6-data", channel, root or self.data, *args]
        result = subprocess.run(command, capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode == 0, success, result.stderr + result.stdout)
        return result.stdout

    def test_restore_rejects_source_removal_without_other_workspace_receipt(self):
        self.tool(*self.mapping, "--apply")
        with closing(sqlite3.connect(self.destination / "workspace.sqlite")) as db, db:
            db.execute("CREATE TABLE transfer_receipts(id TEXT PRIMARY KEY,digest TEXT,result BLOB)")
            db.execute("INSERT INTO transfer_receipts VALUES(?,?,NULL)", (SPACE, ASSET))
            db.execute("INSERT INTO transfer_receipts VALUES(?,?,?)", (OTHER, ASSET, b"{}"))
        self.backup()
        target = self.root / "restored"
        self.tool("restore", self.archive, root=target, success=False)
        self.assertFalse(target.exists())

    def test_import_counts_archives_but_not_purged_workspaces(self):
        ids = [f"A0000000-0000-4000-8000-{number:012}" for number in range(256)]
        with closing(sqlite3.connect(self.catalog)) as db, db:
            db.executescript((HERE.parent / "internal/catalog/workspace_metadata.sql").read_text())
            db.execute("CREATE TABLE purged_workspaces(id TEXT PRIMARY KEY REFERENCES workspaces(id))")
            db.executemany("INSERT INTO workspaces VALUES(?, ?, '이관', ?, ?)",
                           [(key, ORG, USER, key) for key in ids])
            db.executemany("INSERT INTO workspace_metadata VALUES(?, '보관', 1, 1)", [(key,) for key in ids[:2]])
        # A recoverable workspace still uses a slot. Purging one frees exactly one.
        self.tool(*self.mapping, success=False)
        with closing(sqlite3.connect(self.catalog)) as db, db:
            db.execute("INSERT INTO purged_workspaces VALUES(?)", (ids[0],))
        for key, size in zip(ids[:3], (500, 30, 7)):
            folder = self.v2 / key
            folder.mkdir()
            with closing(sqlite3.connect(folder / "workspace.sqlite")) as db, db:
                db.executescript("""CREATE TABLE events(seq, operation, digest, payload);
                    CREATE TABLE assets(hash, size);
                    CREATE TABLE rows(id);
                    CREATE TABLE archive_roots(snapshot BLOB NOT NULL);""")
                db.execute("INSERT INTO archive_roots VALUES(zeroblob(?))", (size,))
        with closing(sqlite3.connect(self.source / "workspace.sqlite")) as db:
            payload, = db.execute("SELECT payload FROM events").fetchone()
        expected = len(payload.encode()) + len(b"asset") + 30 + 7
        self.assertIn(f"조직 사용량 {expected}바이트", self.tool(*self.mapping, "--apply"))
        self.assertTrue(self.destination.is_dir())

    def test_restore_retains_workspace_metadata(self):
        self.tool(*self.mapping, "--apply")
        db = sqlite3.connect(self.catalog)
        with db:
            db.executescript((HERE.parent / "internal/catalog/workspace_metadata.sql").read_text())
            db.execute("INSERT INTO workspace_metadata VALUES(?, '새 이름', 1, 2)", (SPACE,))
        db.close()
        self.tool(*self.mapping, "--apply")
        self.backup()
        target = self.root / "restored"
        self.tool("restore", self.archive, root=target)
        db = sqlite3.connect(target / "v2/catalog.sqlite")
        try:
            self.assertEqual(db.execute("PRAGMA user_version").fetchone(), (2,))
            self.assertEqual(db.execute("SELECT * FROM workspace_metadata").fetchall(),
                             [(SPACE, "새 이름", 1, 2)])
            self.assertFalse(db.execute("SELECT 1 FROM sessions").fetchone())
        finally:
            db.close()

    def test_preview_resume_repeat_and_restore(self):
        self.tool(*self.mapping)
        self.assertFalse(self.destination.exists())
        # Simulate interruption after file rename, before catalog commit.
        shutil.copytree(self.source, self.destination)
        self.tool(*self.mapping, "--apply")
        self.tool(*self.mapping, "--apply")
        self.tool("import", SPACE, USER, ORG, "다른 이름", "--apply", success=False)
        self.backup()
        restored = self.root / "restored"
        self.tool("restore", self.archive, root=restored, channel="prod", success=False)
        self.tool("restore", self.archive, root=restored)
        self.tool("restore", self.archive, root=restored, success=False)
        for root, sessions in ((self.data, 1), (restored, 0)):
            db = sqlite3.connect(root / "v2/catalog.sqlite")
            self.assertEqual(db.execute("SELECT count(*) FROM sessions").fetchone(), (sessions,))
            self.assertEqual(db.execute("SELECT id,organization_id FROM workspaces").fetchall(), [(SPACE, ORG)])
            self.assertEqual(db.execute("SELECT * FROM legacy_bindings").fetchall(),
                             [("https://r6-beta.exe.xyz", SPACE, SPACE, USER)])
            db.close()
            for name in ("workspace.sqlite", "assets/" + ASSET):
                self.assertEqual((self.source / name).read_bytes(), (root / "v2" / SPACE / name).read_bytes())

    def test_restore_checks_external_private_files_and_preserves_inline_snapshots(self):
        self.tool(*self.mapping, "--apply")
        scope = hashlib.sha256(f"{SPACE}\0{USER}\0{OTHER}".encode()).hexdigest()
        path = self.destination / "private-assets" / scope / ASSET
        entry = {"bytes": "@private-v1", "asset": {"hash": ASSET, "size": 5}}
        with closing(sqlite3.connect(self.destination / "workspace.sqlite")) as db, db:
            db.execute("CREATE TABLE private_tabs(workspace,author,id,data)")
            for data in (None, b"opaque @private-v1", b'{"files":[{"bytes":"YQ=="}]}',
                         json.dumps({"files": [entry]}).encode()):
                db.execute("INSERT INTO private_tabs VALUES(?,?,?,?)", (SPACE, USER, OTHER, data))
        target = self.root / "restored"
        self.backup()
        self.tool("restore", self.archive, root=target, success=False)
        path.parent.mkdir(parents=True)
        path.write_bytes(b"wrong")
        self.backup()
        self.tool("restore", self.archive, root=target, success=False)
        path.write_bytes(b"asset")
        self.backup()
        self.tool("restore", self.archive, root=target)
        self.assertEqual((target / path.relative_to(self.data)).read_bytes(), b"asset")

    def test_restore_retires_web_links(self):
        self.tool(*self.mapping, "--apply")
        for path, table in ((self.catalog, "public_routes"), (self.destination / "workspace.sqlite", "web_publications")):
            with closing(sqlite3.connect(path)) as db, db:
                db.executescript(f"CREATE TABLE {table}(token TEXT); INSERT INTO {table} VALUES('published');")
        self.backup()
        target = self.root / "restored"
        self.tool("restore", self.archive, root=target)
        for path, table in ((self.catalog, "public_routes"), (self.destination / "workspace.sqlite", "web_publications")):
            with closing(sqlite3.connect(target / path.relative_to(self.data))) as db:
                self.assertIsNone(db.execute(f"SELECT 1 FROM {table}").fetchone())
            with closing(sqlite3.connect(path)) as db:
                self.assertEqual(db.execute(f"SELECT token FROM {table}").fetchone(), ("published",))

    def test_restore_stops_pending_agent_calls(self):
        self.tool(*self.mapping, "--apply")
        db = sqlite3.connect(self.destination / "workspace.sqlite")
        with db:
            db.executescript("""CREATE TABLE agent_runs(status,worker);
                CREATE TABLE agent_proposals(run);
                INSERT INTO agent_proposals VALUES('unreviewed');
                INSERT INTO agent_runs VALUES('queued',''),('running','old'),('succeeded','');""")
        db.close()
        self.backup()
        target = self.root / "restored"
        self.tool("restore", self.archive, root=target)
        db = sqlite3.connect(target / "v2" / SPACE / "workspace.sqlite")
        try:
            self.assertEqual(db.execute("SELECT * FROM agent_runs ORDER BY rowid").fetchall(),
                             [("failed", ""), ("failed", ""), ("succeeded", "")])
            self.assertEqual(db.execute("SELECT * FROM agent_proposals").fetchall(), [])
        finally:
            db.close()
        with closing(sqlite3.connect(self.destination / "workspace.sqlite")) as source:
            self.assertEqual(source.execute("SELECT * FROM agent_proposals").fetchall(), [("unreviewed",)])

    def test_restore_refuses_missing_document_snapshot(self):
        self.tool(*self.mapping, "--apply")
        db = sqlite3.connect(self.catalog)
        with db:
            folder = HERE.parent / "internal/catalog"
            db.executescript((folder / "workspace_metadata.sql").read_text())
            db.executescript((folder / "sharing.sql").read_text())
            db.execute("INSERT INTO users VALUES(?, 'guest', 'guest@example.invalid', 1)", (OTHER,))
            db.execute("INSERT INTO grants VALUES(?,?,?,?, 'viewer')", (ORG, SPACE, USER, OTHER))
        db.close()
        target = self.root / "restored"
        for migration in (None, "organizations", "agents", "invitations", "invitation_message"):
            if migration:
                with closing(sqlite3.connect(self.catalog)) as db:
                    db.executescript((folder / (migration + ".sql")).read_text())
            self.backup()
            self.tool("restore", self.archive, root=target, success=False)
            self.assertFalse(target.exists())

    def test_restore_discards_invitations_and_rejects_missing_message_column(self):
        self.tool(*self.mapping, "--apply")
        folder = HERE.parent / "internal/catalog"
        with closing(sqlite3.connect(self.catalog)) as db, db:
            for migration in ("workspace_metadata", "sharing", "organizations", "agents", "invitations"):
                db.executescript((folder / (migration + ".sql")).read_text())
            db.execute("INSERT INTO organizations VALUES(?, 'team', NULL)", (OTHER,))
            db.execute("INSERT INTO memberships VALUES(?, ?, 'admin')", (USER, OTHER))
            db.execute("""INSERT INTO organization_invitations
                          VALUES(?,?,?,NULL,'test@example.invalid',1,8888888888,'sent')""", (SPACE, OTHER, USER))
        self.backup()
        self.tool("restore", self.archive, root=self.root / "v6")
        with closing(sqlite3.connect(self.catalog)) as db:
            db.execute("PRAGMA user_version=7")
        self.backup()
        self.tool("restore", self.archive, root=self.root / "incomplete", success=False)
        with closing(sqlite3.connect(self.catalog)) as db, db:
            db.executescript((folder / "invitation_message.sql").read_text())
            db.execute("UPDATE organization_invitations SET message='함께해요'")
        self.backup()
        self.tool("restore", self.archive, root=self.root / "v7")
        for version in (6, 7):
            with closing(sqlite3.connect(self.root / f"v{version}/v2/catalog.sqlite")) as db:
                self.assertEqual(db.execute("PRAGMA user_version").fetchone(), (version,))
                self.assertIsNone(db.execute("SELECT 1 FROM organization_invitations").fetchone())
                self.assertIsNone(db.execute("SELECT 1 FROM sessions").fetchone())
        with closing(sqlite3.connect(self.catalog)) as db:
            self.assertEqual(db.execute("SELECT message FROM organization_invitations").fetchall(), [("함께해요",)])

    def test_only_organization_admin_can_import(self):
        folder = HERE.parent / "internal/catalog"
        db = sqlite3.connect(self.catalog)
        with db:
            for migration in ("workspace_metadata.sql", "sharing.sql", "organizations.sql"):
                db.executescript((folder / migration).read_text())
            db.execute("INSERT INTO users VALUES(?, 'member', 'member@example.invalid', 1)", (OTHER,))
            db.execute("INSERT INTO memberships VALUES(?, ?, 'member')", (OTHER, ORG))
        db.close()
        self.tool("import", SPACE, OTHER, ORG, "내 공간", "--apply", success=False)
        self.assertFalse(self.destination.exists())
        self.tool(*self.mapping, "--apply")
        self.backup()
        self.tool("restore", self.archive, root=self.root / "restored")

    def test_refuse_wrong_target_corruption_and_busy_server(self):
        self.tool(*self.mapping, "--apply", channel="prod", success=False)
        self.tool("import", SPACE, OTHER, ORG, "test", "--apply", success=False)
        self.tool("import", OTHER, USER, ORG, "test", "--apply", success=False)
        with (self.data / ".writer.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            self.tool(*self.mapping, "--apply", success=False)
        asset = self.source / "assets" / ASSET
        asset.write_bytes(b"bad")
        self.tool(*self.mapping, "--apply", success=False)
        asset.write_bytes(b"asset")
        db = sqlite3.connect(self.source / "workspace.sqlite")
        with db:
            db.execute("UPDATE events SET digest='invalid'")
        db.close()
        self.tool(*self.mapping, "--apply", success=False)
        self.assertFalse(self.destination.exists())

    def test_verified_copy_and_invalid_restore(self):
        self.tool(*self.mapping, "--apply")
        self.assertTrue(self.source.is_dir())
        (self.destination / "assets" / ASSET).unlink()
        self.backup()
        target = self.root / "restored"
        self.tool("restore", self.archive, root=target, success=False)
        self.assertFalse(target.exists())


if __name__ == "__main__":
    unittest.main()
