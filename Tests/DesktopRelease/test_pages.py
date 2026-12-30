"""Check the exact Pages feeds visible to clients without network access."""
from contextlib import redirect_stdout
import hashlib
from io import BytesIO, StringIO
import os
import tempfile
from pathlib import Path
import sys
from threading import Barrier
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "script/desktop"))
import pages


class Pages(unittest.TestCase):
    def setUp(self):
        self.sleep = self.enterContext(patch("pages.time.sleep"))
        self.http = self.enterContext(patch("pages.urlopen"))
        self.digests = {name: hashlib.sha256(name.encode()).hexdigest() for name in ("prod", "beta", "preview")}

    def test_require_three_valid_digests_before_requesting_pages(self):
        for invalid in ({}, {"prod": self.digests["prod"]}, {**self.digests, "beta": "wrong"}):
            with self.assertRaises(SystemExit):
                pages.verify_live(invalid)
        self.http.assert_not_called()

    def test_live_check_waits_for_all_feeds(self):
        rounds = Barrier(3, timeout=5)
        replies = {"prod": [None, b"prod", b"prod"], "beta": [b"beta"] * 3,
                   "preview": [b"preview", b"old", b"preview"]}

        def response(url, timeout):
            rounds.wait()
            data = replies[url.split("/")[-2]].pop(0)
            if data is None:
                raise OSError("404")
            return BytesIO(data)

        self.http.side_effect = response
        pages.verify_live(self.digests)
        self.assertEqual([call.args[0] for call in self.sleep.call_args_list], [1, 2])
        self.assertCountEqual([call.args[0] for call in self.http.call_args_list],
                              [f"{pages.SITE}/{channel}/appcast.xml" for channel in replies] * 3)

    def test_stale_200_fails_after_deadline(self):
        def stale(url, timeout):
            channel = url.split("/")[-2]
            return BytesIO(b"previous" if channel == "prod" else channel.encode())

        self.http.side_effect = stale
        with patch("pages.time.monotonic", side_effect=[0, 721]), self.assertRaisesRegex(SystemExit, "prod"):
            pages.verify_live(self.digests)

    def test_ten_second_budget_includes_xml_upload(self):
        with tempfile.TemporaryDirectory() as directory:
            summary = Path(directory) / "summary"
            self.enterContext(patch.dict(os.environ, GITHUB_STEP_SUMMARY=str(summary)))
            self.enterContext(patch("pages.time.monotonic_ns", return_value=11_000_000_000))
            with redirect_stdout(StringIO()) as log:
                pages.report_duration(1_000_000_000)
                self.assertEqual(log.getvalue(), "")
                pages.report_duration(999_999_999)
                self.assertTrue(log.getvalue().startswith("::warning::"))
            self.assertIn("10.000초", summary.read_text())
            with self.assertRaises(SystemExit):
                pages.report_duration(12_000_000_000)
