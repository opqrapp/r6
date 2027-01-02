"""Offline CI credential and encrypted staging tests imported by test_ops.py."""
from functools import cache
import os
from pathlib import Path
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import feedback
import handoff
import release


@cache
def test_secrets():
    pem = subprocess.run(["openssl", "genrsa", "2048"], capture_output=True, check=True).stdout
    if pem.startswith(b"-----BEGIN PRIVATE KEY-----"):
        pem = subprocess.run(["openssl", "rsa", "-traditional"], input=pem,
                             capture_output=True, check=True).stdout
    return {
        "R6_FEEDBACK_GITHUB_APP_ID": "123",
        "R6_FEEDBACK_GITHUB_INSTALLATION_ID": "456",
        "R6_FEEDBACK_GITHUB_PRIVATE_KEY": pem.decode().rstrip(),
        "R6_FEEDBACK_REVIEW_TOKEN": "d" * 64,
    }


class FeedbackDeploy(unittest.TestCase):
    def test_reject_bad_configuration_and_consume_all_secrets(self):
        secrets = test_secrets()
        for key, invalid in zip(secrets, [
            ["0", "1\nX=2", "１", str(2**63)], ["-1", "01", "1.5"],
            ["not a key", "-----BEGIN RSA PRIVATE KEY-----\nAAAA\n-----END RSA PRIVATE KEY-----",
             secrets["R6_FEEDBACK_GITHUB_PRIVATE_KEY"] + "\nextra"],
            ["D" * 64, "d" * 63, "d" * 64 + "\n"],
        ], strict=True):
            for value in invalid:
                with self.subTest(key=key), patch.dict(os.environ, secrets):
                    os.environ[key] = value
                    with self.assertRaises(SystemExit):
                        feedback.read_feedback("beta")
                    self.assertTrue(set(secrets).isdisjoint(os.environ))

    def test_transfer_and_digest_failure_clean_up_stage(self):
        secrets = test_secrets()
        with patch.dict(os.environ, secrets):
            config = feedback.read_feedback("beta")
        pem = secrets["R6_FEEDBACK_GITHUB_PRIVATE_KEY"] + "\n"
        self.assertEqual(config.pem, pem.encode())
        self.assertEqual(config.environment.decode(), (
            "R6_FEEDBACK_GITHUB_APP_ID=123\nR6_FEEDBACK_GITHUB_INSTALLATION_ID=456\n"
            "R6_FEEDBACK_GITHUB_PRIVATE_KEY_FILE=/etc/r6-feedback-github.pem\n"
            "R6_FEEDBACK_ORIGIN=https://r6-beta.exe.xyz\nR6_FEEDBACK_REVIEW_TOKEN=" + "d"*64 + "\n"
        ))
        stage = "/tmp/r6.0123456789"

        def write_file(path, data, *, mode=None):
            if isinstance(data, str):
                data = data.encode()
            self.assertNotIn(b"d"*64, data)
            self.assertNotIn(pem.splitlines()[1].encode(), data)
            if path.endswith(".sealed"):
                self.assertEqual(mode, 0o600)
            (root / Path(path).name).write_bytes(data)

        def run(command, *, check, cwd=None):
            self.assertNotIn("d"*64, str(command))
            self.assertNotIn(pem.splitlines()[1], str(command))
            if command == ["uname", "-m"]:
                return Mock(stdout="x86_64")
            if command == "mktemp -d /tmp/r6.XXXXXXXXXX":
                return Mock(stdout=stage)
            if command == ["rm", "-r", "--", stage]:
                return
            self.assertEqual(cwd, stage)
            if corrupt and "sha256sum feedback.pem" in command:
                return Mock(stdout="bad digest")
            result = subprocess.run(command, shell=isinstance(command, str), cwd=root,
                                    check=check, capture_output=True)
            return SimpleNamespace(stdout=result.stdout.decode(), stdout_bytes=result.stdout)

        for corrupt in (False, True):
            vm = Mock(run=Mock(side_effect=run), write_file=write_file)
            with self.subTest(corrupt=corrupt), tempfile.TemporaryDirectory() as folder:
                root = Path(folder)
                transfer = release.staged(vm, {"server": b"test"}, "probe", feedback=config)
                if corrupt:
                    with self.assertRaisesRegex(SystemExit, "내용이 다릅니다"), transfer:
                        self.fail("corrupt settings reached installation")
                else:
                    with transfer:
                        for name, data in (("feedback.pem", config.pem), ("feedback.env", config.environment)):
                            self.assertEqual((root / name).read_bytes(), data)
                            self.assertEqual((root / name).stat().st_mode & 0o777, 0o600)
                vm.run.assert_called_with(["rm", "-r", "--", stage], check=True)

    def test_installer_argument_only_on_ci_handoff(self):
        for channel in ("prod", "beta"):
            for ci in (True, False):
                vm = Mock()
                vm.name = "r6-" + channel
                vm.run.return_value = Mock(stdout="installed handoff", exit_code=0)
                old = handoff.Running("socket", "before", "old")
                new = handoff.Running("socket", "after", handoff.hashlib.sha256(b"binary").hexdigest())
                config = Mock() if ci else None
                with (patch.object(handoff, "staged") as staged,
                      patch.object(handoff, "running", side_effect=[old, new]),
                      patch.object(handoff, "token_changed", return_value=False),
                      patch.object(handoff.httpx, "Client"),
                      patch.object(handoff, "observe", side_effect=lambda http, action: action())):
                    handoff.deploy(vm, {"r6-server": b"binary"}, "proxy", "token", feedback=config)
                    self.assertIs(staged.call_args.kwargs["feedback"], config)
                    command = ["sudo", "-n", "bash", "install.sh", channel, "handoff"]
                    self.assertEqual(vm.run.call_args.args[0], command + (["feedback"] if ci else []))
