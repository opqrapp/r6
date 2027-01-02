"""Verify R2 recovery with real SQLite and in-memory replicas."""
from contextlib import closing
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import restore
from test_assets import FakeS3

USER, ORG, SPACE, NEW, EMPTY, DOC, ALIAS = [f"00000000-0000-4000-8000-{n:012}" for n in range(7)]
ASSET = hashlib.sha256(b"asset").hexdigest()
BUCKET, PREFIX = "test", "r6/beta"
ENDPOINT = "https://example.invalid"
TXIDS = {"catalog": 22, SPACE: 49, EMPTY: 1000}


class Recovery(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        self.target = self.root / "restored"
        self.v2 = self.root / "v2"
        self.v2.mkdir()
        self.catalog = self.v2 / "catalog.sqlite"
        with closing(sqlite3.connect(self.catalog)) as db, db:
            db.executescript((HERE.parents[1] / "internal/catalog/schema.sql").read_text())
            db.execute("INSERT INTO users VALUES(?, 'test', '')", (USER,))
            db.execute("INSERT INTO sessions VALUES(?,?,8888888888,NULL)", (bytes(32), USER))
            db.execute("INSERT INTO organizations VALUES(?, 'test', ?)", (ORG, USER))
            db.execute("INSERT INTO memberships VALUES(?, ?, 'admin')", (USER, ORG))
            for space in (SPACE, NEW, EMPTY):
                db.execute("INSERT INTO workspaces VALUES(?,?,'test',?,?)", (space, ORG, USER, space))

        self.workspace = self.v2 / SPACE / "workspace.sqlite"
        for space in (SPACE, EMPTY):
            folder = self.v2 / space
            folder.mkdir()
            with closing(sqlite3.connect(folder / "workspace.sqlite")) as db:
                db.executescript("""CREATE TABLE events(seq INTEGER PRIMARY KEY, operation, digest, payload);
                    CREATE TABLE assets(hash, size);
                    CREATE TABLE rows(id);""")
        with closing(sqlite3.connect(self.workspace)) as db, db:
            raw = json.dumps({"workspace": SPACE, "operation": NEW, "seed": True})
            db.execute("INSERT INTO events VALUES(1,?,?,?)", (NEW, hashlib.sha256(raw.encode()).hexdigest(), raw))
            db.execute("INSERT INTO assets VALUES(?,5)", (ASSET,))

        self.s3 = FakeS3()
        self.asset_key = f"{PREFIX}/assets/{SPACE}/{ASSET}"
        self.s3.objects[self.asset_key] = b"asset"
        self.index = restore.backup_index(self.v2, "beta")
        self.enterContext(patch.dict(os.environ, R2_ENDPOINT=ENDPOINT))
        self.reported_txid = None
        self.command = self.enterContext(patch.object(subprocess, "run", side_effect=self.litestream))

    def litestream(self, args, *, input, check, text, timeout, stdout):
        self.assertEqual(args[:5], [restore.LITESTREAM, "restore", "-config", "-", "-no-expand-env"])
        output = args[-1]
        relative = "v2/catalog.sqlite" if output.name == "catalog.sqlite" else f"v2/{output.parent.name}/workspace.sqlite"
        self.assertTrue(str(output).endswith("/" + relative))
        replica = {"type": "s3", "region": "auto", "force-path-style": True,
                   "endpoint": ENDPOINT, "bucket": BUCKET, "path": f"{PREFIX}/{relative}"}
        self.assertEqual(json.loads(input), {"dbs": [{"path": str(output), "replica": replica}]})
        self.assertTrue(check and text and timeout > 0)
        source = self.root / relative
        if "-txid" in args:
            key = "catalog" if output.name == "catalog.sqlite" else output.parent.name
            txid = f"{TXIDS[key]:016x}"
            self.assertEqual(args[5:-1], ["-txid", txid, "-json"])
            self.assertEqual(stdout, subprocess.PIPE)
            previous = source.with_suffix(".previous")
            shutil.copyfile(previous if previous.exists() else source, output)
            result = {"txid": self.reported_txid or txid}
            return subprocess.CompletedProcess(args, 0, stdout=json.dumps(result))
        if source.is_file():
            shutil.copyfile(source, output)
        elif "-if-replica-exists" not in args:
            raise subprocess.CalledProcessError(1, args)

    def recover(self, *, checkpoint=False):
        restore.save_index(self.s3, BUCKET, PREFIX, self.index)
        return restore.restore(self.s3, BUCKET, PREFIX, self.target, "beta", checkpoint=checkpoint)

    def rejected(self, error=ValueError, *, checkpoint=False):
        with self.assertRaises(error):
            self.recover(checkpoint=checkpoint)
        self.assertEqual(list(self.root.iterdir()), [self.v2])

    def test_private_move_requires_a_matching_destination_before_publish(self):
        # A private-only removal does not advance the source event sequence.
        destination = self.v2 / EMPTY / "workspace.sqlite"
        for path in (self.workspace, destination):
            with closing(sqlite3.connect(path)) as db:
                db.executescript("""CREATE TABLE transfer_receipts(id TEXT PRIMARY KEY,digest TEXT,result BLOB);
                    CREATE TABLE private_tabs(workspace,author,id,data);""")
        with closing(sqlite3.connect(self.workspace)) as db, db:
            db.execute("INSERT INTO private_tabs VALUES(?,?,?,?)", (SPACE, USER, DOC, b"private"))
        self.index["txids"] = TXIDS

        def verify(copies):
            for checkpoint in (False, True):
                with self.subTest(copies=copies, checkpoint=checkpoint):
                    self.recover(checkpoint=checkpoint)
                    count = 0
                    for space in (SPACE, EMPTY):
                        with closing(sqlite3.connect(self.target / "v2" / space / "workspace.sqlite")) as db:
                            count += db.execute("SELECT count(data) FROM private_tabs").fetchone()[0]
                    self.assertEqual(count, copies)
                    shutil.rmtree(self.target)

        verify(1)
        with closing(sqlite3.connect(self.workspace)) as db, db:
            db.execute("UPDATE private_tabs SET data=NULL")
            db.execute("INSERT INTO transfer_receipts VALUES(?,?,NULL)", (NEW, ASSET))
        for checkpoint in (False, True):
            self.rejected(checkpoint=checkpoint)
        with closing(sqlite3.connect(destination)) as db, db:
            raw = json.dumps({"workspace": EMPTY, "operation": ALIAS, "seed": True})
            db.execute("INSERT INTO events VALUES(1,?,?,?)", (ALIAS, hashlib.sha256(raw.encode()).hexdigest(), raw))
            db.execute("INSERT INTO transfer_receipts VALUES(?,?,?)", (ALIAS, "0" * 64, b"{}"))
            db.execute("INSERT INTO private_tabs VALUES(?,?,?,?)", (EMPTY, USER, DOC, b"private"))
        self.rejected()
        with closing(sqlite3.connect(destination)) as db, db:
            db.execute("UPDATE transfer_receipts SET digest=?", (ASSET,))
        verify(1)
        with closing(sqlite3.connect(self.workspace)) as db, db:
            db.execute("DELETE FROM transfer_receipts")
            db.execute("UPDATE private_tabs SET data=?", (b"private",))
        verify(2)

    def test_private_reference_never_uses_matching_shared_or_other_scope_bytes(self):
        scope = hashlib.sha256(f"{ALIAS}\0{USER}\0{DOC}".encode()).hexdigest()
        entry = {"bytes": "@private-v1", "asset": {"hash": ASSET, "size": 5}}
        with closing(sqlite3.connect(self.workspace)) as db, db:
            db.execute("CREATE TABLE private_tabs(workspace,author,id,data)")
            db.execute("INSERT INTO private_tabs VALUES(?,?,?,?)",
                       (ALIAS, USER, DOC, json.dumps({"files": [entry]}).encode()))
        key = f"{PREFIX}/private-assets/{SPACE}/{scope}/{ASSET}"
        self.s3.objects[key.replace(scope, ASSET)] = b"asset"
        self.rejected()
        self.s3.objects[key] = b"wrong"
        self.rejected()
        self.s3.objects[key] = b"asset"
        self.assertEqual(self.recover(), (3, 3))
        path = self.target / "v2" / SPACE / "private-assets" / scope / ASSET
        self.assertEqual(path.read_bytes(), b"asset")

    def test_published_absent_and_empty(self):
        self.assertEqual(self.index, {"channel": "beta", "workspaces": {SPACE: 1, NEW: 0, EMPTY: 0}})
        self.assertFalse((self.v2 / NEW).exists())
        self.assertEqual(self.recover(), (3, 1))
        self.assertEqual((self.target / ".channel").read_text(), "beta")
        lock = self.target / ".writer.lock"
        self.assertEqual(lock.read_bytes(), b"")
        self.assertEqual(lock.stat().st_mode & 0o777, 0o600)
        copy = self.target / "v2"
        self.assertEqual((copy / SPACE / "assets" / ASSET).read_bytes(), b"asset")
        self.assertFalse((copy / NEW / "workspace.sqlite").exists())
        self.assertTrue((copy / EMPTY / "workspace.sqlite").is_file())
        for path, count in [(self.catalog, 1), (copy / "catalog.sqlite", 0)]:
            with closing(sqlite3.connect(path)) as db:
                self.assertEqual(db.execute("SELECT count(*) FROM sessions").fetchone(), (count,))
        with self.assertRaises(ValueError):
            self.recover()

    def test_v2_preserves_renamed_and_trashed_workspaces(self):
        metadata = [(SPACE, "휴지통으로 옮긴 공간", 1, 2), (NEW, "변경한 이름", 0, 1)]
        with closing(sqlite3.connect(self.catalog)) as db, db:
            db.executescript((HERE.parents[1] / "internal/catalog/workspace_metadata.sql").read_text())
            db.executemany("INSERT INTO workspace_metadata VALUES(?,?,?,?)", metadata)
        self.index = restore.backup_index(self.v2, "beta")
        self.assertEqual(self.index["workspaces"][SPACE], 1)
        self.assertEqual(self.recover(), (3, 1))
        copy = self.target / "v2"
        with closing(sqlite3.connect(copy / "catalog.sqlite")) as db:
            self.assertEqual(db.execute("PRAGMA user_version").fetchone(), (2,))
            self.assertEqual(db.execute("SELECT workspace_id,display_name,deleted,revision "
                                        "FROM workspace_metadata ORDER BY workspace_id").fetchall(), metadata)
            self.assertEqual(db.execute("SELECT name FROM workspaces WHERE id=?", (SPACE,)).fetchone(), ("test",))
            self.assertIsNone(db.execute("SELECT 1 FROM sessions").fetchone())
        self.assertEqual((copy / SPACE / "assets" / ASSET).read_bytes(), b"asset")

    def test_v2_missing_workspace_metadata_cannot_publish(self):
        with closing(sqlite3.connect(self.catalog)) as db:
            db.execute("PRAGMA user_version=2")
        self.rejected(sqlite3.DatabaseError)

    def test_v3_preserves_sharing_without_sessions(self):
        folder = HERE.parents[1] / "internal/catalog"
        with closing(sqlite3.connect(self.catalog)) as db, db:
            db.executescript((folder / "workspace_metadata.sql").read_text())
            db.executescript((folder / "sharing.sql").read_text())
            db.execute("INSERT INTO users VALUES(?, 'guest', 'guest@example.invalid', 1)", (NEW,))
            db.execute("INSERT INTO grants VALUES(?, ?, '', ?, 'viewer')", (EMPTY, SPACE, NEW))
        self.assertEqual(self.recover(), (3, 1))
        with closing(sqlite3.connect(self.target / "v2/catalog.sqlite")) as db:
            self.assertEqual(db.execute("PRAGMA user_version").fetchone(), (3,))
            self.assertEqual(db.execute("SELECT * FROM grants").fetchall(), [(EMPTY, SPACE, "", NEW, "viewer")])
            self.assertEqual(db.execute("SELECT email_verified FROM users WHERE id=?", (USER,)).fetchone(), (0,))
            self.assertIsNone(db.execute("SELECT 1 FROM sessions").fetchone())

    def test_v3_missing_grants_cannot_publish(self):
        with closing(sqlite3.connect(self.catalog)) as db:
            db.executescript((HERE.parents[1] / "internal/catalog/workspace_metadata.sql").read_text())
            db.executescript("ALTER TABLE users ADD COLUMN email_verified INTEGER; PRAGMA user_version=3;")
        self.rejected(sqlite3.DatabaseError)

    def test_v4_preserves_organization_roles_without_sessions(self):
        folder = HERE.parents[1] / "internal/catalog"
        with closing(sqlite3.connect(self.catalog)) as db, db:
            for migration in ("workspace_metadata.sql", "sharing.sql", "organizations.sql"):
                db.executescript((folder / migration).read_text())
            db.execute("INSERT INTO organizations VALUES(?, 'team', NULL)", (DOC,))
            db.execute("INSERT INTO users VALUES(?, 'member', 'member@example.invalid', 1)", (NEW,))
            db.execute("INSERT INTO memberships VALUES(?, ?, 'admin'), (?, ?, 'member')", (USER, DOC, NEW, DOC))
        self.assertEqual(self.recover(), (3, 1))
        with closing(sqlite3.connect(self.target / "v2/catalog.sqlite")) as db:
            self.assertEqual(db.execute("PRAGMA user_version").fetchone(), (4,))
            self.assertEqual(set(db.execute("SELECT * FROM memberships")),
                             {(USER, ORG, "admin"), (USER, DOC, "admin"), (NEW, DOC, "member")})
            self.assertIsNone(db.execute("SELECT 1 FROM sessions").fetchone())

    def test_v5_preserves_agent_settings_and_sealed_token(self):
        folder = HERE.parents[1] / "internal/catalog"
        agent = (NEW, DOC, EMPTY, "작가", "https://api.example.org/v1", "test", "요약", b"z" * 64)
        with closing(sqlite3.connect(self.catalog)) as db, db:
            for migration in ("workspace_metadata.sql", "sharing.sql", "organizations.sql", "agents.sql"):
                db.executescript((folder / migration).read_text())
            db.execute("INSERT INTO organizations VALUES(?, 'team', NULL)", (DOC,))
            db.execute("INSERT INTO memberships VALUES(?, ?, 'admin')", (USER, DOC))
            db.execute("INSERT INTO organization_agents VALUES(?,?,?,?,?,?,?,?)", agent)
        self.assertEqual(self.recover(), (3, 1))
        with closing(sqlite3.connect(self.target / "v2/catalog.sqlite")) as db:
            self.assertEqual(db.execute("PRAGMA user_version").fetchone(), (5,))
            self.assertEqual(db.execute("SELECT * FROM organization_agents").fetchall(), [agent])
            self.assertIsNone(db.execute("SELECT 1 FROM sessions").fetchone())

    def test_v6_discards_pending_invitations(self):
        self.check_discarded_invitation(6)

    def test_v7_discards_invitations_and_messages(self):
        self.check_discarded_invitation(7)

    def test_v8_keeps_grants_but_discards_pending_management(self):
        self.check_discarded_invitation(8)

    def test_v9_discards_pending_admin_invitations(self):
        self.check_discarded_invitation(9)

    def test_v10_discards_pending_workspace_invitations(self):
        self.check_discarded_invitation(10)

    def check_discarded_invitation(self, version):
        folder = HERE.parents[1] / "internal/catalog"
        with closing(sqlite3.connect(self.catalog)) as db, db:
            for migration in ("workspace_metadata", "sharing", "organizations", "agents", "invitations"):
                db.executescript((folder / (migration + ".sql")).read_text())
            db.execute("INSERT INTO organizations VALUES(?, 'team', NULL)", (DOC,))
            db.execute("INSERT INTO memberships VALUES(?, ?, 'admin')", (USER, DOC))
            db.execute("""INSERT INTO organization_invitations
                          VALUES(?,?,?,NULL,'test@example.invalid',1,8888888888,'failed')""", (NEW, DOC, USER))
            if version >= 7:
                db.executescript((folder / "invitation_message.sql").read_text())
                db.execute("UPDATE organization_invitations SET message='함께해요'")
            if version >= 8:
                for migration in ("access", "management"):
                    db.executescript((folder / (migration + ".sql")).read_text())
                db.execute("INSERT INTO workspace_access VALUES(?,'')", (SPACE,))
                db.execute("INSERT INTO organization_grants VALUES(?,?,'viewer')", (SPACE, DOC))
                db.execute("INSERT INTO management_requests VALUES(?,?,?,?,?,'test',0)", (SPACE, NEW, USER, ORG, DOC))
                db.execute("INSERT INTO workspace_access VALUES(?,'pending')", (NEW,))
                db.execute("INSERT INTO organization_grants VALUES(?,?,'editor')", (NEW, DOC))
                db.execute("INSERT INTO pending_access VALUES(?)", (NEW,))
                db.execute("INSERT INTO users VALUES(?, 'former', '', 1)", (ALIAS,))
                db.execute("INSERT INTO organization_blocks VALUES(?,?)", (ORG, ALIAS))
            if version >= 9:
                db.executescript((folder / "invitation_role.sql").read_text())
                db.execute("UPDATE organization_invitations SET role='admin'")
            if version >= 10:
                db.executescript((folder / "workspace_invitations.sql").read_text())
                db.execute("INSERT INTO server_admin_identities VALUES('admin@example.invalid',?)", (USER,))
                db.execute("""INSERT INTO workspace_invitations
                              VALUES(?,?,?,?,NULL,'new@example.invalid',1,8888888888,'sent','','editor')""",
                           (NEW, SPACE, ORG, USER))
        self.assertEqual(self.recover(), (3, 1))
        with closing(sqlite3.connect(self.target / "v2/catalog.sqlite")) as db:
            if version >= 10:
                self.assertEqual(db.execute("SELECT * FROM server_admin_identities").fetchall(),
                                 [("admin@example.invalid", USER)])
                self.assertIsNone(db.execute("SELECT 1 FROM workspace_invitations").fetchone())
            self.assertIsNone(db.execute("SELECT 1 FROM organization_invitations").fetchone())
            self.assertIsNone(db.execute("SELECT 1 FROM sessions").fetchone())
            self.assertEqual(db.execute("SELECT count(*) FROM memberships").fetchone(), (2,))
            if version >= 8:
                self.assertIsNone(db.execute("SELECT 1 FROM management_requests").fetchone())
                self.assertEqual(db.execute("SELECT count(*) FROM organization_grants").fetchone(), (2,))
                self.assertEqual(db.execute("SELECT * FROM organization_blocks").fetchone(), (ORG, ALIAS))

    def test_v5_missing_agents_cannot_publish(self):
        folder = HERE.parents[1] / "internal/catalog"
        with closing(sqlite3.connect(self.catalog)) as db, db:
            for migration in ("workspace_metadata.sql", "sharing.sql", "organizations.sql"):
                db.executescript((folder / migration).read_text())
            db.execute("PRAGMA user_version=5")
        self.rejected(sqlite3.DatabaseError)

    def test_v3_document_grant_requires_its_snapshot(self):
        folder = HERE.parents[1] / "internal/catalog"
        with closing(sqlite3.connect(self.catalog)) as db, db:
            db.executescript((folder / "workspace_metadata.sql").read_text())
            db.executescript((folder / "sharing.sql").read_text())
            db.execute("INSERT INTO users VALUES(?, 'guest', 'guest@example.invalid', 1)", (NEW,))
            db.execute("INSERT INTO grants VALUES(?,?,?,?, 'editor')", (ALIAS, SPACE, DOC, NEW))
        # Replica predates the invitation, then contains a mismatched seed.
        self.rejected()
        op = {"workspace": ALIAS, "seed": True, "operation": NEW, "changes": [{"id": DOC}]}
        with closing(sqlite3.connect(self.workspace)) as db, db:
            db.execute("CREATE TABLE entries(id TEXT PRIMARY KEY)")
            db.execute("INSERT INTO entries VALUES(?)", (DOC,))
            db.executescript((HERE.parents[1] / "projections.sql").read_text())
            db.execute("INSERT INTO projections VALUES(?,?)", (ALIAS, DOC))
            wrong = json.dumps({**op, "workspace": SPACE})
            db.execute("INSERT INTO projected_events VALUES(?,1,1,?)", (ALIAS, wrong))
        self.rejected()
        with closing(sqlite3.connect(self.workspace)) as db, db:
            db.execute("UPDATE projected_events SET body=?", (json.dumps(op),))
        self.assertEqual(self.recover(), (3, 1))
        with closing(sqlite3.connect(self.target / "v2" / SPACE / "workspace.sqlite")) as db:
            self.assertEqual(db.execute("SELECT * FROM projections").fetchall(), [(ALIAS, DOC)])
            self.assertEqual(restore.data.sharing_bytes(db, [(ALIAS, DOC)]), len(json.dumps(op).encode()))

    def test_shared_comment_scope_and_replacements(self):
        with closing(sqlite3.connect(":memory:")) as db:
            db.executescript("""
                CREATE TABLE projections(id,document);
                CREATE TABLE comment_events(seq,id,thread,document,author,payload);
                CREATE TABLE projected_comments(workspace,seq,source_seq,replacement_seq,anchor_visible);
                INSERT INTO projections VALUES('view','doc');
                INSERT INTO comment_events VALUES(1,'root','root','doc','a','{"body":"before"}');
                INSERT INTO comment_events VALUES(2,'edit','root','doc','a','{"targetID":"root","body":"now"}');
                INSERT INTO projected_comments VALUES('view',1,1,2,1);
            """)
            restore.data.check_shared_comments(db)
            for change in ("UPDATE projected_comments SET seq=2",
                           "UPDATE projected_comments SET anchor_visible=2",
                           "UPDATE projections SET document='private'",
                           "UPDATE comment_events SET author='b' WHERE seq=2",
                           """UPDATE comment_events SET payload='{"targetID":"other"}' WHERE seq=2"""):
                with self.subTest(change=change), self.assertRaises(ValueError), db:
                    db.execute(change)
                    restore.data.check_shared_comments(db)

    def test_comments_restore_metadata_quota_and_independent_sequence(self):
        payload = json.dumps({"id": NEW, "threadID": NEW, "documentID": EMPTY, "body": "선택한 문장"})
        (self.workspace.parent / "assets").mkdir()
        (self.workspace.parent / "assets" / ASSET).write_bytes(b"asset")
        before = restore.data.check_space(self.workspace.parent, published=True)[0]
        with closing(sqlite3.connect(self.workspace)) as db, db:
            db.execute("CREATE TABLE comment_events(seq,id,thread,document,author,resolved,payload)")
            db.execute("INSERT INTO comment_events VALUES(1,?,?,?,?,0,?)", (NEW, NEW, EMPTY, USER, payload))
        self.index = restore.backup_index(self.v2, "beta")
        self.assertEqual(self.index["comments"], {SPACE: 1})
        self.index["comments"][SPACE] = 2
        self.rejected()
        self.index["comments"][SPACE] = 1
        with closing(sqlite3.connect(self.workspace)) as db, db:
            db.execute("UPDATE comment_events SET document=?", (ORG,))
        self.rejected()
        with closing(sqlite3.connect(self.workspace)) as db, db:
            db.execute("UPDATE comment_events SET document=?", (EMPTY,))
        self.assertEqual(self.recover(), (3, 1))
        restored = self.target / "v2" / SPACE
        self.assertEqual(restore.data.check_space(restored, published=True)[0], before + len(payload.encode()))
        with closing(sqlite3.connect(restored / "workspace.sqlite")) as db:
            self.assertEqual(db.execute("SELECT author,payload FROM comment_events").fetchone(), (USER, payload))

    def test_restored_agent_requests_need_manual_retry(self):
        original = [("queued", ""), ("running", "old"), ("succeeded", ""), ("cancelled", ""), ("failed", "")]
        with closing(sqlite3.connect(self.workspace)) as db, db:
            db.execute("CREATE TABLE agent_runs(status,worker)")
            db.executemany("INSERT INTO agent_runs VALUES(?,?)", original)
        self.assertEqual(self.recover(), (3, 1))
        with closing(sqlite3.connect(self.workspace)) as db:
            self.assertEqual(db.execute("SELECT * FROM agent_runs ORDER BY rowid").fetchall(), original)
        with closing(sqlite3.connect(self.target / "v2" / SPACE / "workspace.sqlite")) as db:
            self.assertEqual(db.execute("SELECT * FROM agent_runs ORDER BY rowid").fetchall(),
                             [("failed", ""), ("failed", ""), *original[2:]])

    def test_unknown_catalog_version_cannot_publish(self):
        for version in (0, 11):
            with closing(sqlite3.connect(self.catalog)) as db:
                db.execute(f"PRAGMA user_version={version}")
            self.rejected()

    def test_explicit_checkpoint_can_precede_pending_attachment(self):
        self.index["txids"] = TXIDS
        shutil.copyfile(self.workspace, self.workspace.with_suffix(".previous"))
        with closing(sqlite3.connect(self.workspace)) as db, db:
            db.execute("INSERT INTO assets VALUES(?,3)", (hashlib.sha256(b"new").hexdigest(),))
        self.rejected(FileNotFoundError)
        self.command.reset_mock()
        self.assertEqual(self.recover(checkpoint=True), (3, 1))
        self.assertEqual(self.command.call_count, 3)
        self.assertTrue(all("-txid" in call.args[0] for call in self.command.call_args_list))

    def test_checkpoint_rejects_missing_unknown_and_malformed_txids(self):
        self.rejected(checkpoint=True)
        for txids in ({"catalog": 1}, {SPACE: 1}, {**TXIDS, "../escape": 1},
                      {**TXIDS, SPACE: 0}, {**TXIDS, SPACE: 1 << 64}, {**TXIDS, SPACE: True}):
            self.index["txids"] = txids
            self.rejected(checkpoint=True)
        self.command.assert_not_called()

    def test_checkpoint_needs_exact_history_and_catalog(self):
        self.index["txids"] = TXIDS
        self.reported_txid = "0000000000000001"
        self.rejected(checkpoint=True)
        self.reported_txid = None
        del self.index["workspaces"][NEW]
        self.rejected(checkpoint=True)

    def test_wrong_channel_invalid_inventory_or_target(self):
        self.index["channel"] = "prod"
        self.rejected()
        self.index["channel"] = "beta"
        for seq in (-1, False, "0"):
            self.index["workspaces"][SPACE] = seq
            self.rejected()
        self.target.symlink_to(self.root / "missing")
        with self.assertRaises(ValueError):
            self.recover()
        self.command.assert_not_called()

    def test_catalog_and_history_must_reach_recorded_minimum(self):
        self.index["workspaces"][SPACE] = 2
        self.rejected()
        self.index["workspaces"][SPACE] = 1
        with closing(sqlite3.connect(self.catalog)) as db, db:
            db.execute("DELETE FROM workspaces WHERE id=?", (NEW,))
        self.rejected()

    def test_uncertain_or_migrated_space_requires_replica(self):
        del self.index["workspaces"][NEW]
        self.rejected(subprocess.CalledProcessError)
        self.index["workspaces"][NEW] = 0
        with closing(sqlite3.connect(self.catalog)) as db, db:
            db.execute("INSERT INTO legacy_bindings VALUES('test',?,?,?)", (NEW, NEW, USER))
        self.rejected(subprocess.CalledProcessError)
        with self.assertRaises(ValueError):
            restore.backup_index(self.v2, "beta")

    def test_newer_replica_wins_even_if_previously_empty(self):
        self.index["workspaces"][SPACE] = 0
        self.assertEqual(self.recover(), (3, 1))
        self.assertTrue((self.target / "v2" / SPACE / "workspace.sqlite").is_file())

    def test_missing_asset_and_corrupt_history_never_publish(self):
        del self.s3.objects[self.asset_key]
        self.rejected(FileNotFoundError)
        self.s3.objects[self.asset_key] = b"asset"
        with closing(sqlite3.connect(self.workspace)) as db, db:
            db.execute("UPDATE events SET digest='bad'")
        self.rejected()
        self.workspace.write_bytes(b"corrupt")
        self.rejected(sqlite3.DatabaseError)

    def test_corrupt_catalog_cannot_publish(self):
        with closing(sqlite3.connect(self.catalog)) as db, db:
            db.execute("PRAGMA foreign_keys=OFF")
            db.execute("DELETE FROM users")
        self.rejected()

    def test_backup_rejects_workspace_symlink(self):
        (self.v2 / NEW).symlink_to(self.v2 / SPACE)
        with self.assertRaises(ValueError):
            restore.backup_index(self.v2, "beta")

    def test_invalid_workspace_id_cannot_escape(self):
        with closing(sqlite3.connect(self.catalog)) as db, db:
            db.execute("UPDATE workspaces SET id='../outside' WHERE id=?", (NEW,))
        self.rejected()
        with self.assertRaises(ValueError):
            restore.backup_index(self.v2, "beta")


if __name__ == "__main__":
    unittest.main()
