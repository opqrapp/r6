# /// script
# requires-python = ">=3.11"
# dependencies = ["exedev==0.7.0", "httpx>=0.27,<1"]
# ///
import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

import httpx

import release
import server


class Operations(unittest.TestCase):
    def test_wrong_machine_is_untouched(self):
        client = Mock()
        vm = client.vm.return_value
        vm.https_url = "https://r6-prod.exe.xyz"
        vm.tags = ["r6-sync-beta"]
        with self.assertRaises(SystemExit):
            server.private_vm(client, "prod", True)
        vm.share.port.assert_not_called()
        vm.tags = ["r6-sync-prod"]
        vm.share.show.return_value = {"status": "public", "port": 8000}
        with self.assertRaises(SystemExit):
            server.private_vm(client, "prod", True)
        vm.share.port.assert_not_called()
        vm.share.show.return_value = {"status": "private", "port": 8787}
        self.assertIs(server.private_vm(client, "prod", True), vm)

    def test_init_does_not_rotate_credentials(self):
        client = Mock()
        with patch.object(server, "private_vm"), patch.object(server, "credentials", return_value=["vm", "a"*64]):
            server.run(client, "beta", "init")
        client.exec.assert_not_called()

    def test_production_requires_same_bundle(self):
        with tempfile.TemporaryDirectory() as folder:
            build = Path(folder)
            (build / "r6-server").write_bytes(b"tested")
            with patch.object(release, "BUILD", build), patch.object(release, "RECEIPT", build / "receipt"):
                with patch.object(release.subprocess, "run"):
                    _, digest = release.release("beta")
                release.RECEIPT.write_text(digest)
                self.assertEqual(release.release("prod")[1], digest)
                (build / "r6-server").write_bytes(b"changed")
                with self.assertRaises(SystemExit):
                    release.release("prod")

    def test_auth_layers(self):
        headers = []

        def handle(request):
            headers.append((request.headers.get("X-Exedev-Authorization"), request.headers.get("Authorization")))
            return httpx.Response(404 if len(headers) == 3 else 401)

        with httpx.Client(transport=httpx.MockTransport(handle), base_url="https://test.invalid") as client:
            release.verify(client, "outer", "inner")
        self.assertEqual(headers, [(None, None), ("Bearer outer", None), ("Bearer outer", "Bearer inner")])

    def test_backup_only_removes_verified_temporary_archive(self):
        data = b"sample"
        vm = Mock()
        path = "/var/backups/r6-sync/r6-sync-20260101T021000Z-0123ABcd.tar.gz"

        def run(command, **kw):
            if "on_stdout_bytes" in kw:
                kw["on_stdout_bytes"](data)
            return Mock(stdout=path if isinstance(command, str) else digest)

        vm.run.side_effect = run
        with tempfile.TemporaryDirectory() as root, patch.object(release, "BACKUPS", Path(root)):
            digest = "bad"
            with self.assertRaises(SystemExit):
                release.backup(vm, "beta")
            self.assertNotIn("unlink", str(vm.run.call_args_list))
            digest = hashlib.sha256(data).hexdigest()
            self.assertEqual(release.backup(vm, "beta").read_bytes(), data)
            vm.run.assert_called_with(["sudo", "-n", "unlink", path], check=True)


if __name__ == "__main__":
    unittest.main()
