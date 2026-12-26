"""Check deployment identity, status polling and the exact feeds visible to clients."""
import hashlib
from io import BytesIO
import json
import os
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "script/desktop"))
import pages


class Pages(unittest.TestCase):
    def setUp(self):
        self.enterContext(patch("pages.time.sleep"))
        self.enterContext(patch.dict(os.environ, ACTIONS_ID_TOKEN_REQUEST_URL="https://example.invalid/token",
                                     ACTIONS_ID_TOKEN_REQUEST_TOKEN="example"))
        self.http = self.enterContext(patch("pages.urlopen"))
        self.command = self.enterContext(patch("pages.subprocess.check_output"))

    def test_unique_build_version_per_run_attempt_and_artifact(self):
        versions = {pages.build_version(*values) for values in
                    [(1, 1, 7), (2, 1, 7), (1, 2, 7), (1, 1, 8)]}
        self.assertEqual(len(versions), 4)
        for version in versions:
            self.assertRegex(version, "^[0-9a-f]{40}$")

    def test_post_once_and_poll_returned_id(self):
        self.http.return_value = BytesIO(b'{"value":"test-jwt"}')
        self.command.side_effect = [b'{"id":123}', subprocess.CalledProcessError(1, "gh"),
                                    "deployment_in_progress", "succeed"]
        version = pages.build_version(1, 1, 7)
        pages.deploy(7, version)
        post, *reads = self.command.call_args_list
        self.assertEqual(post.args[0], ["gh", "api", pages.ENDPOINT, "--method", "POST", "--input", "-"])
        self.assertEqual(json.loads(post.kwargs["input"]), {
            "artifact_id": 7, "pages_build_version": version, "oidc_token": "test-jwt",
        })
        for read in reads:
            self.assertEqual(read.args[0], ["gh", "api", pages.ENDPOINT + "/123", "--jq", ".status"])

    def test_failed_deployment_is_not_submitted_again(self):
        self.http.return_value = BytesIO(b'{"value":"test-jwt"}')
        self.command.side_effect = [b'{"id":"abc"}', "deployment_failed"]
        with self.assertRaisesRegex(SystemExit, "deployment_failed"):
            pages.deploy(7, "abc")
        self.assertEqual(self.command.call_count, 2)

    def test_live_check_waits_for_both_channels(self):
        self.http.side_effect = [OSError("404"), BytesIO(b"beta"), BytesIO(b"prod"), BytesIO(b"old"),
                                 BytesIO(b"prod"), BytesIO(b"beta")]
        pages.verify_live({name: hashlib.sha256(name.encode()).hexdigest() for name in ("prod", "beta")})
        self.assertEqual([call.args[0] for call in self.http.call_args_list],
                         [f"{pages.SITE}/{channel}/appcast.xml" for channel in ("prod", "beta")] * 3)
        self.command.assert_not_called()

    def test_stale_200_fails_after_deadline(self):
        self.http.return_value = BytesIO(b"previous")
        with patch("pages.time.monotonic", side_effect=[0, 721]), self.assertRaisesRegex(SystemExit, "prod"):
            pages.verify_live({"prod": hashlib.sha256(b"current").hexdigest()})
        self.command.assert_not_called()
