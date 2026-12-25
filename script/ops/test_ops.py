# /// script
# requires-python = ">=3.11"
# dependencies = ["exedev==0.7.0", "httpx>=0.27,<1"]
# ///
import hashlib
from pathlib import Path
import tempfile
from threading import Event
import unittest
from unittest.mock import Mock, patch

import httpx

import handoff
import release
import server


class Operations(unittest.TestCase):
    def test_wrong_machine_is_untouched(self):
        client = Mock()
        vm = client.vm.return_value
        vm.name = "r6-prod"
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
                self.assertIn("r6-sync.socket", release.FILES)
                release.RECEIPT.write_text(digest)
                with self.assertRaises(SystemExit):
                    release.release("prod")
                release.record_handoff(digest)
                self.assertEqual(release.release("prod")[1], digest)
                with patch.object(release.subprocess, "run"):
                    release.release("beta")
                self.assertFalse(release.RECEIPT.exists())
                release.record_handoff(digest)
                (build / "r6-server").write_bytes(b"changed")
                with self.assertRaises(SystemExit):
                    release.release("prod")

    def test_activation_must_keep_socket_and_change_service(self):
        vm = Mock()
        old = handoff.Running("a"*32, "b"*32, "c"*64)
        new = handoff.Running(old.socket, "d"*32, "e"*64)
        for after in (new, new._replace(socket="f"*32), new._replace(service=old.service),
                      new._replace(binary=old.binary)):
            with self.subTest(after=after):
                vm.run.side_effect = [Mock(stdout="installed handoff\n", exit_code=0),
                                      Mock(stdout=f"{after.socket}\n\n{after.service}\n{after.binary}  /proc/42/exe\n")]
                if after == new:
                    self.assertEqual(handoff.activate(vm, "/tmp/stage", old, new.binary), new)
                else:
                    with self.assertRaises(SystemExit):
                        handoff.activate(vm, "/tmp/stage", old, new.binary)
        vm.run.side_effect = [Mock(exit_code=75)]
        with self.assertRaisesRegex(SystemExit, "보류"):
            handoff.activate(vm, "/tmp/stage", old, new.binary)

    def test_beta_exercises_real_restart_after_bootstrap_or_rotation(self):
        for channel, before, rotated, restarts in [
            ("beta", None, False, 2), ("beta", "active", False, 1),
            ("beta", "active", True, 2), ("prod", None, False, 1),
        ]:
            vm = Mock()
            vm.name = "r6-" + channel
            with (self.subTest(channel=channel, before=before, rotated=rotated),
                  patch.object(handoff, "staged"), patch.object(handoff, "running", return_value=before),
                  patch.object(handoff, "token_changed", return_value=rotated),
                  patch.object(handoff, "activate") as switch,
                  patch.object(handoff.httpx, "Client"),
                  patch.object(handoff, "observe", side_effect=lambda http, action: action()) as probe):
                handoff.deploy(vm, {"r6-server": b"tested"}, "proxy", "token")
                self.assertEqual(switch.call_count, restarts)
                self.assertEqual(probe.call_count, int(channel == "beta"))

    def test_continuity_checks_span_restart_and_reject_transient_errors(self):
        started, restarted = Event(), Event()
        def request(req):
            if req.method == "HEAD":
                return httpx.Response(503 if fail and restarted.is_set() else 404)
            self.assertEqual(req.url.query, b"after=0&wait=20")
            started.set()
            self.assertTrue(restarted.wait(2))
            return httpx.Response(200, json={"events": [], "hasMore": False})

        def switch():
            self.assertTrue(started.wait(2))
            restarted.set()

        with httpx.Client(transport=httpx.MockTransport(request), base_url="https://test.invalid") as client:
            fail = False
            handoff.observe(client, switch)
            started.clear()
            restarted.clear()
            fail = True
            with self.assertRaisesRegex(SystemExit, "503"):
                handoff.observe(client, switch)

    def test_early_poll_failure_prevents_switch(self):
        switch = Mock()
        http = Mock()
        http.head.return_value.status_code = 404
        with patch.object(handoff, "ThreadPoolExecutor") as pool:
            poll = pool.return_value.__enter__.return_value.submit.return_value
            poll.done.return_value = True
            with self.assertRaisesRegex(SystemExit, "대기 조회"):
                handoff.observe(http, switch)
        switch.assert_not_called()

    def test_failed_beta_does_not_authorize_production(self):
        vm = Mock(https_url="https://r6-beta.exe.xyz")
        with (patch.object(server, "private_vm", return_value=vm),
              patch.object(server, "credentials", return_value=["proxy", "a"*64]),
              patch.object(server, "release", return_value=({}, "digest")),
              patch.object(handoff, "deploy") as deploy,
              patch.object(server, "verify") as verify,
              patch.object(server, "record_handoff") as receipt):
            deploy.side_effect = SystemExit("handoff failed")
            with self.assertRaises(SystemExit):
                server.run(Mock(), "beta", "deploy")
            receipt.assert_not_called()
            deploy.side_effect = None
            verify.side_effect = SystemExit("proxy failed")
            with self.assertRaises(SystemExit):
                server.run(Mock(), "beta", "deploy")
            receipt.assert_not_called()
            verify.side_effect = None
            server.run(Mock(), "beta", "deploy")
            receipt.assert_called_once_with("digest")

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
