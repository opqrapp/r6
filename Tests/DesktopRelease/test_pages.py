"""Check the exact Pages feeds visible to clients without network access."""
import hashlib
from io import BytesIO
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "script/desktop"))
import pages


class Pages(unittest.TestCase):
    def setUp(self):
        self.enterContext(patch("pages.time.sleep"))
        self.http = self.enterContext(patch("pages.urlopen"))
        self.digests = {name: hashlib.sha256(name.encode()).hexdigest() for name in ("prod", "beta", "preview")}

    def test_require_three_valid_digests_before_requesting_pages(self):
        for invalid in ({}, {"prod": self.digests["prod"]}, {**self.digests, "beta": "wrong"}):
            with self.assertRaises(SystemExit):
                pages.verify_live(invalid)
        self.http.assert_not_called()

    def test_live_check_waits_for_all_feeds(self):
        self.http.side_effect = [OSError("404"), BytesIO(b"beta"), BytesIO(b"preview"),
                                 BytesIO(b"prod"), BytesIO(b"beta"), BytesIO(b"old"),
                                 BytesIO(b"prod"), BytesIO(b"beta"), BytesIO(b"preview")]
        pages.verify_live(self.digests)
        self.assertEqual([call.args[0] for call in self.http.call_args_list],
                         [f"{pages.SITE}/{channel}/appcast.xml" for channel in ("prod", "beta", "preview")] * 3)

    def test_stale_200_fails_after_deadline(self):
        self.http.side_effect = [BytesIO(b"previous"), BytesIO(b"beta"), BytesIO(b"preview")]
        with patch("pages.time.monotonic", side_effect=[0, 721]), self.assertRaisesRegex(SystemExit, "prod"):
            pages.verify_live(self.digests)
