# /// script
# requires-python = ">=3.11"
# dependencies = ["exedev==0.7.0", "httpx>=0.27,<1"]
# ///
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
from threading import Event
import unittest
from unittest.mock import Mock, call, patch

import httpx

from test_beta_login import ExerciseLogin
from test_feedback import FeedbackDeploy, test_secrets
import handoff
import release
import server


def mock_go(command, **kwargs):
    assert command[:2] == ["go", "build"] and kwargs["check"]
    binary = command[command.index("-o") + 1]
    assert binary.is_absolute() and not binary.exists()
    binary.write_bytes(b"new build")


class DeployCredentials(unittest.TestCase):
    def setUp(self):
        env = dict(test_secrets(), GITHUB_ACTIONS="true", R6_CI_DEPLOY="beta", EXE_TOKEN="infra",
                   R6_VM_VISIBILITY="private", EXE_VM_TOKEN="proxy", R6_PROBE_TOKEN="a"*64)
        self.enterContext(patch.dict(os.environ, env, clear=True))
        self.enterContext(patch.object(server.sys, "argv", ["server.py", "beta", "deploy"]))
        self.enterContext(patch.object(os, "umask"))
        self.client = self.enterContext(patch.object(server.exedev, "Client"))
        self.workkit = self.enterContext(patch.object(server, "workkit", side_effect=AssertionError))
        self.vm = Mock(https_url="https://test.invalid")
        self.enterContext(patch.object(server, "target_vm", return_value=self.vm))
        self.build = self.enterContext(patch.object(server, "release", return_value=({}, "hash")))
        self.deploy = self.enterContext(patch.object(handoff, "deploy"))
        self.receipt = self.enterContext(patch.object(server, "record_handoff"))

    def test_ci_requires_explicit_matching_deploy_and_all_secrets(self):
        for key in ("GITHUB_ACTIONS", "R6_CI_DEPLOY", "R6_VM_VISIBILITY", *server.KEYS, *test_secrets()):
            with self.subTest(missing=key), patch.dict(os.environ), self.assertRaises(SystemExit):
                del os.environ[key]
                server.main()
        for args in (["prod", "deploy"], ["beta", "init"], ["beta", "backup"]):
            with (self.subTest(args=args), patch.object(server.sys, "argv", ["server.py", *args]),
                  self.assertRaises(SystemExit)):
                server.main()
        with patch.dict(os.environ, EXE_VM_TOKEN="invalid\n"), self.assertRaises(SystemExit):
            server.main()
        self.client.assert_not_called()
        self.workkit.assert_not_called()

    def test_local_deploy_ignores_parent_tokens(self):
        del os.environ["GITHUB_ACTIONS"], os.environ["R6_CI_DEPLOY"]
        with (patch.object(server, "credentials", side_effect=[["local"], ["vm", "b"*64]]) as keys,
              patch.object(httpx, "Client"), patch.object(server, "verify") as verify):
            server.main()
            self.client.assert_called_once_with(token="local")
            self.assertEqual(keys.call_args_list, [call("infra"), call("beta")])
            self.deploy.assert_called_once_with(self.vm, {}, "vm", "b"*64)
            self.receipt.assert_called_once_with("hash")
            verify.assert_called_once()

    def test_bandwidth_uses_only_authenticated_status(self):
        with (patch.object(httpx, "Client") as client, patch.object(server, "verify") as verify,
              patch("builtins.print") as output):
            http = client.return_value.__enter__.return_value
            response = http.get.return_value
            response.status_code = 200
            response.json.return_value = {"routes": {route: {"sentBytes": 1048576, "receivedBytes": 0}
                for route in ("workspace", "personal", "published", "snapshots", "r2Put", "r2Get")}}
            server.run(Mock(), "beta", "bandwidth", ci_tokens=("proxy", "a"*64))
            verify.assert_called_once_with(http, "proxy", "a"*64)
            http.get.assert_called_once_with("/internal/status?attachments=1")
            output.assert_any_call("R2 · 서버 송신 2.00 MiB · 서버 수신 0.00 MiB")
            self.deploy.assert_not_called()
            self.build.assert_not_called()

    def test_bad_ci_auth_stops_before_build_or_install(self):
        with (patch.object(httpx, "Client"),
              patch.object(server, "verify", side_effect=SystemExit("rejected")),
              self.assertRaisesRegex(SystemExit, "rejected")):
            server.main()
        self.build.assert_not_called()
        self.deploy.assert_not_called()
        self.receipt.assert_not_called()

    def test_ci_checks_auth_before_and_after_deploy_with_fresh_clients(self):
        os.environ["R6_CI_DEPLOY"] = "prod"
        server.sys.argv[1] = "prod"
        probes = []

        def check(request):
            probes.append((request.headers.get("X-Exedev-Authorization"), request.headers.get("Authorization")))
            return httpx.Response(204 if "Authorization" in request.headers and
                                  request.url.path == "/internal/status" else 401)

        def release_files(channel, *, ci):
            self.assertTrue(ci)
            self.assertEqual(channel, "prod")
            self.assertEqual(len(probes), 4)
            self.assertTrue(set((*server.KEYS, *test_secrets())).isdisjoint(os.environ))
            return {}, "hash"

        clients = [httpx.Client(base_url="https://test.invalid", transport=httpx.MockTransport(check))
                   for _ in range(2)]
        self.build.side_effect = release_files
        with patch.object(httpx, "Client", side_effect=clients):
            server.main()
        self.client.assert_called_once_with(token="infra")
        self.deploy.assert_called_once()
        self.assertEqual(self.deploy.call_args.args, (self.vm, {}, "proxy", "a"*64))
        self.assertIn(b"R6_FEEDBACK_ORIGIN=https://r6-prod.exe.xyz\n",
                      self.deploy.call_args.kwargs["feedback"].environment)
        expected = [(None, None), ("Bearer proxy", None), ("Bearer proxy", "Bearer " + "a"*64)]
        self.assertEqual(probes, (expected + expected[-1:]) * 2)
        self.receipt.assert_not_called()

    def test_ci_checks_new_binary_without_local_receipt(self):
        checked = []

        def build_or_check(command, **kwargs):
            if command[0] == "go":
                return mock_go(command, **kwargs)
            self.assertTrue(kwargs["check"])
            self.assertEqual(command[-2], release.SOURCE / "deploy/test-handoff.py")
            self.assertEqual(command[-1].read_bytes(), b"new build")
            checked.append(command[-1])

        self.build.side_effect = release.release
        with (tempfile.TemporaryDirectory() as folder,
              patch.object(release, "RECEIPT", Path(folder) / "verified-beta"),
              patch.object(subprocess, "run", side_effect=build_or_check),
              patch.object(httpx, "Client"), patch.object(server, "verify")):
            (Path(folder) / "r6-server").write_bytes(b"stale")
            for channel in ("beta", "prod"):
                server.run(Mock(), channel, "deploy", ci_tokens=("proxy", "a"*64), feedback=Mock())
            self.assertEqual(len(set(checked)), 2)
            self.assertTrue(all(not binary.exists() for binary in checked))
            self.assertEqual(self.deploy.call_count, 2)
            for install in self.deploy.call_args_list:
                self.assertEqual(install.args[1]["r6-server"], b"new build")
            self.receipt.assert_not_called()
            self.assertFalse(release.RECEIPT.exists())

    def test_ci_build_or_handoff_failure_blocks_install(self):
        def fail_handoff(command, **kwargs):
            if command[0] == "go":
                return mock_go(command, **kwargs)
            raise subprocess.CalledProcessError(1, command)

        self.build.side_effect = release.release
        for step, fail in [("build", subprocess.CalledProcessError(1, "go")), ("handoff", fail_handoff)]:
            with (self.subTest(step=step), patch.object(httpx, "Client"), patch.object(server, "verify"),
                  patch.object(subprocess, "run", side_effect=fail), self.assertRaises(subprocess.CalledProcessError)):
                server.run(Mock(), "prod", "deploy", ci_tokens=("proxy", "a"*64), feedback=Mock())
        self.deploy.assert_not_called()


class Operations(unittest.TestCase):
    def test_wrong_machine_is_untouched(self):
        client = Mock()
        vm = client.vm.return_value
        vm.name = "r6-prod"
        vm.https_url = "https://r6-prod.exe.xyz"
        vm.tags = ["r6-sync-beta"]
        with self.assertRaises(SystemExit):
            server.target_vm(client, "prod", True, "private")
        vm.share.port.assert_not_called()
        vm.tags = ["r6-sync-prod"]
        vm.share.show.return_value = {"status": "public", "port": 8000}
        with self.assertRaises(SystemExit):
            server.target_vm(client, "prod", True, "private")
        vm.share.port.assert_not_called()
        vm.share.show.return_value = {"status": "private", "port": 8787}
        self.assertIs(server.target_vm(client, "prod", True, "private"), vm)

    def test_public_deploy_is_explicit_and_never_changes_visibility(self):
        client = Mock()
        vm = client.vm.return_value
        vm.name = "r6-beta"
        vm.https_url = "https://r6-beta.exe.xyz"
        vm.tags = ["r6-sync-beta"]
        vm.share.show.return_value = {"status": "public", "port": 8787}
        with self.assertRaises(SystemExit):
            server.target_vm(client, "beta", False, "private")
        with self.assertRaises(SystemExit):
            server.run(client, "beta", "transition", visibility="public")
        with (patch.object(server, "credentials", return_value=["proxy", "a"*64]),
              patch.object(server, "release", return_value=({}, "digest")),
              patch.object(handoff, "deploy") as deploy,
              patch.object(server, "verify") as verify,
              patch.object(server, "record_handoff")):
            server.run(client, "beta", "deploy", visibility="public")
            deploy.assert_called_once_with(vm, {}, None, "a"*64)
            self.assertIsNone(verify.call_args.args[1])
        self.assertTrue(all(c == call.show() for c in vm.share.mock_calls))

    def test_init_does_not_rotate_credentials(self):
        client = Mock()
        with patch.object(server, "target_vm"), patch.object(server, "credentials", return_value=["vm", "a"*64]):
            server.run(client, "beta", "init")
        client.exec.assert_not_called()

    def test_local_production_rebuild_requires_same_bundle(self):
        with (tempfile.TemporaryDirectory() as folder,
              patch.object(release, "RECEIPT", Path(folder) / "verified-beta"),
              patch.object(subprocess, "run", side_effect=mock_go) as build):
            _, digest = release.release("beta")
            self.assertIn("r6-sync.socket", release.FILES)
            release.RECEIPT.write_text(digest)
            with self.assertRaises(SystemExit):
                release.release("prod")
            release.record_handoff(digest)
            self.assertEqual(release.release("prod")[1], digest)
            self.assertEqual(build.call_count, 3)
            release.release("beta")
            self.assertFalse(release.RECEIPT.exists())
            release.record_handoff(digest)
            build.side_effect = lambda command, **kw: command[-2].write_bytes(b"changed")
            with self.assertRaises(SystemExit):
                release.release("prod")

    def test_missing_socket_bootstraps_even_if_login_shell_logout_fails(self):
        with tempfile.TemporaryDirectory() as home:
            # An explicit exit in a non-interactive login shell runs .bash_logout.
            (Path(home) / ".bash_logout").write_text("false\n")

            def run(command, *, check):
                return subprocess.run(
                    ["bash", "--noprofile", "--norc", "--login", "-c",
                     "systemctl() { return 4; }\n" + command],
                    env={"HOME": home, "PATH": "/usr/bin:/bin"},
                    check=check, text=True, capture_output=True,
                )

            self.assertIsNone(handoff.running(Mock(run=run)))

    def test_activation_must_keep_socket_and_change_service(self):
        vm = Mock()
        vm.name = "r6-beta"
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
                handoff.deploy(vm, {"r6-server": b"tested"}, "proxy", "token", transition=not before)
                self.assertEqual(switch.call_count, restarts)
                self.assertEqual(probe.call_count, int(channel == "beta"))

    def test_continuity_checks_span_restart_and_reject_transient_errors(self):
        started, restarted = Event(), Event()
        def request(req):
            if req.method == "HEAD":
                return httpx.Response(503 if fail and restarted.is_set() else 204)
            self.assertEqual(req.url.query, b"wait=20")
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
        http.head.return_value.status_code = 204
        with patch.object(handoff, "ThreadPoolExecutor") as pool:
            poll = pool.return_value.__enter__.return_value.submit.return_value
            poll.done.return_value = True
            with self.assertRaisesRegex(SystemExit, "대기 조회"):
                handoff.observe(http, switch)
        switch.assert_not_called()

    def test_failed_beta_does_not_authorize_production(self):
        vm = Mock(https_url="https://r6-beta.exe.xyz")
        with (patch.object(server, "target_vm", return_value=vm),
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
            return httpx.Response(204 if len(headers) == 3 and request.url.path == "/internal/status" else 401)

        with httpx.Client(transport=httpx.MockTransport(handle), base_url="https://test.invalid") as client:
            release.verify(client, "outer", "inner")
        self.assertEqual(headers, [(None, None), ("Bearer outer", None), ("Bearer outer", "Bearer inner"),
                                   ("Bearer outer", "Bearer inner")])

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
