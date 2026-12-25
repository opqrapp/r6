"""Exercise directory discovery and recovery with Litestream, without network access."""
from contextlib import closing, contextmanager
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import time
import unittest

BINARY = os.environ.get("LITESTREAM_BIN") or shutil.which("litestream")
CONFIG = Path(__file__).with_name("litestream.yml")
CATALOG = Path("catalog.sqlite")
FIRST, SECOND = [Path(f"00000000-0000-4000-8000-{i:012}/workspace.sqlite") for i in (1, 2)]


@unittest.skipUnless(BINARY, "Set LITESTREAM_BIN to the Litestream executable")
class Litestream(unittest.TestCase):
    def setUp(self):
        # Keep the control socket path short on macOS.
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory(dir="/tmp"))).resolve()
        self.data = self.root / "v2"
        self.meta = self.root / "meta"
        self.socket = self.root / "control.sock"
        self.replica = self.root / "replica"
        self.env = {"R2_BACKUP_BUCKET": "test", "R2_ENDPOINT": "https://example.invalid",
                    "R6_BACKUP_PREFIX": str(self.replica)}
        self.config = self.root / "litestream.yml"
        config = CONFIG.read_text()
        for path, local in (("/var/lib/r6-sync/v2", self.data), ("/var/lib/r6-litestream", self.meta),
                            ("/run/r6-litestream/control.sock", self.socket), ("type: s3", "type: file")):
            self.assertEqual(config.count(path), 1)
            config = config.replace(path, str(local))
        self.config.write_text(config + "\nlogging: {level: warn}\n")

    def command(self, *args):
        return subprocess.check_output([BINARY, *args], env=self.env, text=True, timeout=15)

    def write(self, relative, value):
        path = self.data / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        with closing(sqlite3.connect(path)) as db, db:
            db.execute("CREATE TABLE IF NOT EXISTS events(value)")
            db.execute("INSERT INTO events VALUES(?)", (value,))

    @contextmanager
    def replicate(self):
        daemon = subprocess.Popen([BINARY, "replicate", "-config", self.config], env=self.env)
        try:
            yield daemon
        finally:
            daemon.terminate()
            try:
                daemon.wait(timeout=15)
            except subprocess.TimeoutExpired:
                daemon.kill()
                daemon.wait()
                raise
            self.assertEqual(daemon.returncode, 0)

    def wait_for_upload(self, daemon, relative, previous=()):
        replica = self.replica / "v2" / relative
        deadline = time.monotonic() + 15
        while not set(replica.rglob("*.ltx")).difference(previous):
            self.assertIsNone(daemon.poll())
            if time.monotonic() >= deadline:
                self.fail(f"automatic replication timed out for {relative}")
            time.sleep(0.1)
        self.assertTrue((self.meta / f"{relative}-litestream").is_dir())
        with closing(sqlite3.connect((self.data / relative).as_uri() + "?mode=ro", uri=True)) as db:
            self.assertEqual(db.execute("PRAGMA journal_mode").fetchone(), ("wal",))

    def sync(self, relative):
        output = self.command("sync", "-wait", "-json", "-timeout", "10", "-socket", self.socket,
                              self.data / relative)
        result = json.loads(output)
        self.assertGreater(result["txid"], 0)
        self.assertEqual(result["replica_txid"], result["txid"])
        return result["txid"]

    def restore(self, relative, expected, txid=None):
        flags = ["-txid", f"{txid:016x}"] if txid else []
        destination = self.root / ("checkpoint" if txid else "restored") / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        self.command("restore", *flags, "-o", destination, (self.replica / "v2" / relative).as_uri())
        with closing(sqlite3.connect(destination.as_uri() + "?mode=ro", uri=True)) as db:
            self.assertEqual(db.execute("PRAGMA integrity_check").fetchall(), [("ok",)])
            self.assertEqual(db.execute("SELECT value FROM events ORDER BY rowid").fetchall(), expected)

    def test_s3_config(self):
        report = json.loads(self.command("doctor", "-config", CONFIG, "-json"))
        self.assertEqual([finding["status"] for finding in report["findings"]], ["ok"], report)
        self.assertEqual(report["findings"][0]["bucket"], self.env["R2_BACKUP_BUCKET"])
        self.assertEqual(report["findings"][0]["effective_region"], "auto")

    def test_live_discovery_changes_and_restart(self):
        self.write(CATALOG, 1)
        self.write(FIRST, 2)
        with self.replicate() as daemon:
            self.wait_for_upload(daemon, CATALOG)
            self.write(SECOND, 3)
            self.wait_for_upload(daemon, FIRST)
            self.wait_for_upload(daemon, SECOND)
            before = self.sync(SECOND)
            self.write(SECOND, 4)
            checkpoint = self.sync(SECOND)
            self.assertGreater(checkpoint, before)
            self.write(SECOND, 5)
            self.assertGreater(self.sync(SECOND), checkpoint)
            self.restore(SECOND, [(3,), (4,)], checkpoint)
            self.restore(SECOND, [(3,), (4,), (5,)])

        previous = set((self.replica / "v2" / FIRST).rglob("*.ltx"))
        self.write(FIRST, 6)
        with self.replicate() as daemon:
            self.wait_for_upload(daemon, FIRST, previous)
            self.sync(CATALOG)
            self.sync(FIRST)
            self.restore(CATALOG, [(1,)])
            self.restore(FIRST, [(2,), (6,)])


if __name__ == "__main__":
    unittest.main()
