"""Exercise release selection in a disposable repository without network access."""
from contextlib import chdir, redirect_stdout
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import promotion

REPO = "example/r6"
TAG = "server-v0.10.2"


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def run(sha, number=1, **overrides):
    return {
        "head_sha": sha, "head_branch": "main", "event": "push",
        "path": ".github/workflows/server-beta.yml",
        "repository": {"full_name": REPO}, "head_repository": {"full_name": REPO},
        "run_number": number,
        "status": "completed", "conclusion": "success", **overrides,
    }


class Promotion(unittest.TestCase):
    def setUp(self):
        self.enterContext(chdir(self.enterContext(tempfile.TemporaryDirectory())))
        self.enterContext(patch.dict(os.environ, {
            "PATH": os.environ["PATH"], "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull,
            "GITHUB_REPOSITORY": REPO, "GITHUB_REF_NAME": TAG,
        }, clear=True))
        git("init", "-q", "-b", "main")
        git("config", "user.name", "Test")
        git("config", "user.email", "test@example.invalid")
        self.beta = self.commit("apps/server/main.go")

    def commit(self, *paths):
        for path in paths:
            file = Path(path)
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text("test")
        git("add", ".")
        git("commit", "-qm", "검사용 변경")
        sha = git("rev-parse", "HEAD")
        git("update-ref", "refs/remotes/origin/main", sha)
        return sha

    def select(self, sha, *pages):
        os.environ["GITHUB_SHA"] = sha
        git("update-ref", "HEAD", sha)
        git("update-ref", f"refs/tags/{TAG}", sha)
        check_output = subprocess.check_output

        def output(args, **kwargs):
            if args[0] == "git":
                return check_output(args, **kwargs)
            self.assertEqual(args[:4], ["gh", "api", "--paginate", "--slurp"])
            self.assertTrue(args[4].startswith(f"repos/{REPO}/actions/workflows/server-beta.yml/runs?"))
            return json.dumps([{"workflow_runs": runs} for runs in pages])

        with patch.object(subprocess, "check_output", output), redirect_stdout(io.StringIO()) as result:
            promotion.main()
        return result.getvalue()

    def test_release_after_app_changes_uses_nearest_push_across_pages(self):
        self.commit("apps/server/changes.go")
        pushed = self.commit("apps/desktop/feature.swift")
        tag = self.commit("apps/server/README.md", "apps/server/deploy/notes.md",
                          "apps/server/.gitignore", "script/ops/daily_backup.py")
        newer = self.commit("apps/server/later.go")
        self.assertIn(pushed, self.select(tag, [run(newer, 3), run(self.beta)], [run(pushed, 2)]))

    def test_tagged_push_and_unrelated_runs(self):
        ignored = [run(self.beta, 2, event="pull_request"), run(self.beta, 3, head_branch="dev")]
        self.assertIn(self.beta, self.select(self.beta, [run(self.beta), *ignored]))
        with self.assertRaisesRegex(SystemExit, "기록"):
            self.select(self.beta, ignored)

    def test_newer_failure_or_pending_run_blocks_older_success(self):
        tag = self.commit("README.md")
        for status, conclusion in [("completed", "failure"), ("in_progress", None), ("queued", None)]:
            with self.subTest(status=status), self.assertRaisesRegex(SystemExit, "성공"):
                self.select(tag, [run(self.beta), run(tag, 2), run(tag, 3, status=status, conclusion=conclusion)])

    def test_changed_inputs_require_new_beta(self):
        paths = ["apps/server/go.sum", "apps/server/deploy/r6-sync.socket", "script/ops/handoff.py",
                 "script/server.sh", "script/deploy.sh", ".github/workflows/server-beta.yml",
                 ".github/workflows/server-prod.yml"]
        tag = self.commit(*paths)
        matched = git("ls-files", "--", *promotion.SERVER_PATHS).splitlines()
        self.assertCountEqual(matched, ["apps/server/main.go", *paths])
        with self.assertRaisesRegex(SystemExit, "서버 또는 배포"):
            self.select(tag, [run(self.beta)])

    def test_second_parent_is_not_a_main_release(self):
        other = self.commit("side.txt")
        merge = git("commit-tree", "HEAD^{tree}", "-p", self.beta, "-p", other, "-m", "병합")
        git("update-ref", "refs/remotes/origin/main", merge)
        with self.assertRaisesRegex(SystemExit, "main"):
            self.select(other, [run(other)])

    def test_untrusted_beta_source(self):
        for fields in [{"repository": {"full_name": "fork/r6"}}, {"path": "other.yml"},
                       {"head_repository": {"full_name": "fork/r6"}}]:
            with self.subTest(fields=fields), self.assertRaises(SystemExit):
                self.select(self.beta, [run(self.beta, **fields)])

    def test_only_three_canonical_version_numbers(self):
        for tag in ["v1.2.3", "server-v1.2", "server-v01.2.3", "server-v1.02.3", "server-v1.2.03",
                    "server-v1.2.3-rc", "server-v1.2.3+build", "server-v1.2.３"]:
            with self.subTest(tag=tag), self.assertRaisesRegex(SystemExit, "형식"):
                promotion.release_history(tag, self.beta)


if __name__ == "__main__":
    unittest.main()
