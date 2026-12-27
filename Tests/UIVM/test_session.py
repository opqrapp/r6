"""Exercise the host queue without starting Tart or any GUI."""
from pathlib import Path
import os
import subprocess as sp
import tempfile
import unittest
from unittest.mock import patch

from script.ui_vm import runner, session


class SessionTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.share = self.home / "input"
        self.share.mkdir()
        for name, value in (("HOME", self.home), ("SHARE", self.share)):
            self.replace(session, name, value)
        self.tart = self.replace(session, "tart")
        self.replace(session, "executable", lambda: "/opt/homebrew/bin/tart")
        self.replace(session, "print", create=True)
        self.replace(runner, "print", create=True)

    def replace(self, obj, name, *args, **kwargs):
        change = patch.object(obj, name, *args, **kwargs)
        self.addCleanup(change.stop)
        return change.start()

    def test_start_clones_only_the_dedicated_base_and_drops_secrets(self):
        self.replace(session, "machines", lambda: {session.BASE: "stopped"})
        with patch.dict(os.environ, TART_HOME="/other", R6_SYNC_TOKEN="test"), patch.object(sp, "Popen") as child:
            runner.run("start", [])
        self.tart.assert_any_call("clone", session.BASE, session.VM)
        self.tart.assert_any_call("set", session.VM, "--cpu", "2", "--memory", "4096",
                                   "--display", "1920x1080", "--no-display-refit", "--random-mac")
        options = child.call_args.kwargs
        self.assertTrue(options["start_new_session"])
        self.assertEqual(options["env"]["TART_HOME"], str(self.home))
        self.assertNotIn("R6_SYNC_TOKEN", options["env"])

    def test_no_implicit_download_or_adoption(self):
        for states in ({}, {session.BASE: "stopped", session.VM: "running"}):
            with patch.object(session, "machines", return_value=states), self.assertRaises(RuntimeError):
                runner.run("start", [])
        self.tart.assert_not_called()

    def test_running_verification_blocks_stop_and_duplicate_boot(self):
        with session.lock("queue.lock"):
            with self.assertRaises(RuntimeError):
                runner.run("stop", [])
            runner.run("start", [])
        with session.lock("owner.lock"):
            self.assertTrue(session.owned())
            runner.run("start", [])
        self.assertFalse(session.owned())
        self.tart.assert_not_called()

    def test_stop_keeps_busy_when_shutdown_is_unconfirmed(self):
        busy = self.home / "busy"
        for state in ("suspended", None):
            with self.subTest(state=state), patch.object(session, "machines", return_value={session.VM: state}):
                busy.touch()
                with self.assertRaisesRegex(RuntimeError, str(state)):
                    runner.run("stop", [])
                self.assertTrue(busy.exists())
        self.tart.assert_not_called()

    def test_stop_clears_busy_only_for_stopped_or_absent_vm(self):
        busy = self.home / "busy"
        for states in ({session.VM: "stopped"}, {}):
            with self.subTest(states=states), patch.object(session, "machines", return_value=states):
                busy.touch()
                runner.run("stop", [])
                self.assertFalse(busy.exists())
        self.tart.assert_called_once_with("delete", session.VM)

    def test_idle_shutdown_rechecks_queue_and_uses_original_executable(self):
        binary = "/opt/homebrew/bin/tart"
        (self.home / "last-use").touch()
        with patch.object(session, "IDLE", 0), patch.object(sp, "Popen") as launch:
            proc = launch.return_value.__enter__.return_value
            proc.poll.side_effect = [None, None]
            proc.wait.side_effect = [sp.TimeoutExpired("vm", 1), sp.TimeoutExpired("vm", 1), 0]
            proc.returncode = 0
            with session.lock("owner.lock") as fd, patch.object(session, "lock") as queue:
                queue.return_value.__enter__.side_effect = [None, object()]
                self.assertEqual(session.supervise(binary, os.dup(fd.fileno())), 0)
        self.assertEqual(queue.call_count, 2)
        self.assertEqual(launch.call_args.args[0], [
            binary, "run", session.VM, "--no-graphics", "--no-clipboard", "--no-audio",
            "--net-host", f"--dir=r6-ui:{self.share}:ro"])
        self.tart.assert_called_once_with("exec", session.VM, "/usr/bin/sudo", "-n", "/sbin/shutdown",
                                          "-h", "now", binary=binary, timeout=10, capture_output=True)

    def test_guest_failure_preserves_status_and_cleans_the_share(self):
        (self.share / "run-abandoned").mkdir()
        self.replace(session, "owned", lambda: True)
        self.replace(runner, "verifier", lambda: Path(__file__))
        stop = self.replace(session, "stop")
        self.tart.side_effect = [None, sp.CalledProcessError(37, "guest")]
        args = ["--trial", "one two", "$(false)"]
        with patch.object(sp, "run"), self.assertRaises(sp.CalledProcessError) as failure:
            runner.execute("audit", args)
        self.assertEqual(failure.exception.returncode, 37)
        self.assertEqual(self.tart.call_args.args[-4:], ("audit", *args))
        stop.assert_called_once()
        self.assertEqual(list(self.share.iterdir()), [])

    def test_lost_session_never_runs_a_host_test(self):
        self.replace(session, "owned", lambda: False)
        self.replace(runner, "verifier", lambda: Path(__file__))
        stop = self.replace(session, "stop")
        with patch.object(sp, "run") as shell, self.assertRaises(RuntimeError):
            runner.execute("checks", [])
        self.assertEqual(shell.call_count, 1)
        self.assertEqual(shell.call_args.args[0][1].name, "payload.sh")
        self.tart.assert_not_called()
        stop.assert_called_once()
