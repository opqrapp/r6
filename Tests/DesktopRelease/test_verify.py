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
    return {"tag_name": tag, "prerelease": "-beta." in tag, "draft": False, "id": 42, **overrides}


class DesktopRelease(unittest.TestCase):
    def setUp(self):
        self.enterContext(chdir(self.enterContext(tempfile.TemporaryDirectory())))
        self.enterContext(patch.dict(os.environ, {
            "PATH": os.environ["PATH"], "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull,
            "GITHUB_REPOSITORY": REPO, "GITHUB_EVENT_PATH": "event", "GITHUB_OUTPUT": "output",
            "GITHUB_RUN_NUMBER": "1", "DESKTOP_PROMOTION": "1",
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
        return Path("output").read_text()

    def test_beta_release_and_canonical_versions(self):
        self.assertEqual(verify.parse_tag(BETA), ("beta", "0.10.2", 1))
        self.assertEqual(verify.parse_tag(PROD), ("prod", "0.10.2", 0))
        for tag in ["server-v0.10.2", "v1.2.3", "desktop-v00.2.3", "desktop-v1.2", "desktop-v1.2.３",
                    f"{PROD}-beta.0", f"{PROD}-beta.01", f"{PROD}-rc.1", f"{BETA}+build"]:
            with self.subTest(tag=tag), self.assertRaises(ValueError):
                verify.parse_tag(tag)
        self.assertEqual(self.check(BETA), "channel=beta\nbuild=2\n")

    def test_only_beta_can_build_the_production_version(self):
        self.assertEqual(verify.build_version(BETA), "0.10.2")
        with self.assertRaisesRegex(ValueError, "승격"):
            verify.build_version(PROD)

    def test_old_workflow_cannot_rebuild_for_prod(self):
        del os.environ["DESKTOP_PROMOTION"]
        self.pages = [[self.beta_run()]]
        with self.assertRaisesRegex(SystemExit, "워크플로"):
            self.check(PROD)
        self.assertFalse(Path("output").exists())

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

    def test_promotion_keeps_latest_matching_beta_build_across_pages(self):
        second = f"{PROD}-beta.2"
        git("tag", second)
        self.releases[second] = release(second)
        self.pages = [[self.beta_run(head_branch=PROD, run_number=11), self.beta_run()],
                      [self.beta_run(head_branch=second, run_number=8)]]
        os.environ["GITHUB_RUN_NUMBER"] = "11"
        self.assertEqual(self.check(PROD), f"channel=prod\nbuild=9\nbeta_tag={second}\n")

    def test_missing_build_identity_blocks_promotion(self):
        for number in (None, 0, "7", True):
            self.pages = [[self.beta_run(run_number=number)]]
            with self.subTest(number=number), self.assertRaisesRegex(SystemExit, "실행 번호"):
                self.check(PROD)
        os.environ["GITHUB_RUN_NUMBER"] = "0"
        with self.assertRaisesRegex(SystemExit, "실행 번호"):
            self.check(BETA)
        self.assertFalse(Path("output").exists())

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
