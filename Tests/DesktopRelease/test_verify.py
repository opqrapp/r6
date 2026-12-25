"""Exercise release gates with real Git refs and no GitHub credentials."""
from contextlib import chdir
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "script/desktop"))
import verify

REPO = "example/r6"
PROD = "desktop-v0.10.2"
BETA = f"{PROD}-beta.1"


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def release(tag, **overrides):
    return {"tag_name": tag, "prerelease": tag == BETA, "draft": False, "id": 42, **overrides}


class DesktopRelease(unittest.TestCase):
    def setUp(self):
        self.enterContext(chdir(self.enterContext(tempfile.TemporaryDirectory())))
        self.enterContext(patch.dict(os.environ, {
            "PATH": os.environ["PATH"], "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull,
            "GITHUB_REPOSITORY": REPO, "GITHUB_EVENT_PATH": "event", "GITHUB_OUTPUT": "output",
            "GITHUB_RUN_NUMBER": "1",
        }, clear=True))
        git("init", "-q", "-b", "main")
        git("config", "user.name", "Test")
        git("config", "user.email", "test@example.invalid")
        git("commit", "-qm", "최초 커밋", "--allow-empty")
        self.base = git("rev-parse", "HEAD")
        git("commit", "-qm", "릴리스 대상", "--allow-empty")
        self.sha = git("rev-parse", "HEAD")
        git("tag", "-am", "베타", BETA)
        git("tag", PROD)
        git("update-ref", "refs/remotes/origin/main", self.sha)
        self.releases = {BETA: release(BETA), PROD: release(PROD)}
        self.pages = []

    def beta_run(self, **overrides):
        return {
            "event": "release", "path": ".github/workflows/desktop-release.yml",
            "head_sha": self.sha, "head_branch": BETA, "run_number": 7,
            "repository": {"full_name": REPO}, "head_repository": {"full_name": REPO},
            "status": "completed", "conclusion": "success", **overrides,
        }

    def api(self, endpoint, *options):
        if "/actions/" in endpoint:
            self.assertEqual(options, ("--paginate", "--slurp"))
            self.assertIn(f"repos/{REPO}/actions/workflows/desktop-release.yml/runs?", endpoint)
            self.assertIn(f"head_sha={self.sha}", endpoint)
            return [{"workflow_runs": page} for page in self.pages]
        self.assertTrue(endpoint.startswith(f"repos/{REPO}/releases/tags/"))
        return self.releases[endpoint.split("/")[-1]]

    def check(self, tag, action="published", **overrides):
        os.environ.update(GITHUB_SHA=self.sha, GITHUB_REF_NAME=tag, GITHUB_REF=f"refs/tags/{tag}")
        Path("event").write_text(json.dumps({"action": action, "release": release(tag, **overrides)}))
        with patch.object(verify, "api", self.api):
            verify.main()
        self.assertEqual(Path("output").read_text(), f"channel={'beta' if tag == BETA else 'prod'}\nbuild=2\n")

    def test_beta_release_and_canonical_versions(self):
        self.assertEqual(verify.parse_tag(BETA), ("beta", "0.10.2", 1))
        self.assertEqual(verify.parse_tag(PROD), ("prod", "0.10.2", 0))
        for tag in ["server-v0.10.2", "v1.2.3", "desktop-v00.2.3", "desktop-v1.2", "desktop-v1.2.３",
                    f"{PROD}-beta.0", f"{PROD}-beta.01", f"{PROD}-rc.1", f"{BETA}+build"]:
            with self.subTest(tag=tag), self.assertRaises(ValueError):
                verify.parse_tag(tag)
        self.check(BETA)

    def test_mismatched_channel_or_replaced_release(self):
        for tag, options in [(BETA, {"prerelease": False}), (PROD, {"prerelease": True}),
                             (BETA, {"draft": True}), (BETA, {"action": "edited"}), (BETA, {"id": 1})]:
            with self.subTest(tag=tag, options=options), self.assertRaises(SystemExit):
                self.check(tag, **options)
        self.releases[BETA]["prerelease"] = False
        with self.assertRaises(SystemExit):
            self.check(BETA)

    def test_moved_tag_and_non_main_commit(self):
        git("update-ref", f"refs/tags/{PROD}", self.base)
        with self.assertRaisesRegex(SystemExit, "체크아웃"):
            self.check(PROD)
        merge = git("commit-tree", "HEAD^{tree}", "-p", self.base, "-p", self.sha, "-m", "병합")
        git("update-ref", "refs/remotes/origin/main", merge)
        with self.assertRaisesRegex(SystemExit, "main"):
            self.check(BETA)

    def test_matching_success_across_pages(self):
        self.pages = [[self.beta_run(head_branch=PROD, run_number=9)], [self.beta_run()]]
        self.check(PROD)

    def test_prod_needs_successful_matching_beta(self):
        for fields in [{"head_sha": self.base}, {"head_branch": "desktop-v0.10.3-beta.1"},
                       {"event": "push"}, {"path": ".github/workflows/server-beta.yml"},
                       {"head_repository": {"full_name": "fork/r6"}}, {"repository": {"full_name": "fork/r6"}}]:
            self.pages = [[self.beta_run(**fields)]]
            with self.subTest(fields=fields), self.assertRaisesRegex(SystemExit, "성공"):
                self.check(PROD)
        for state in [{"conclusion": "failure"}, {"status": "in_progress", "conclusion": None}]:
            self.pages = [[self.beta_run(run_number=8, head_branch=f"{PROD}-beta.2", **state)], [self.beta_run()]]
            with self.subTest(state=state), self.assertRaisesRegex(SystemExit, "성공"):
                self.check(PROD)
        self.pages = [[self.beta_run()]]
        git("update-ref", f"refs/tags/{BETA}", self.base)
        with self.assertRaisesRegex(SystemExit, "베타 태그"):
            self.check(PROD)


if __name__ == "__main__":
    unittest.main()
