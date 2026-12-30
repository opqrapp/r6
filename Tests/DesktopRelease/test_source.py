"""Check which release build a publisher can consume, without GitHub access."""
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "script/desktop"))
import source

REPO = "opqrapp/r6"
PROD = "desktop-v0.1.2"
BETA = f"{PROD}-beta.2"


class ReleaseSource(unittest.TestCase):
    def setUp(self):
        self.run = {
            "id": 42, "run_attempt": 1, "run_number": 7, "status": "in_progress",
            "event": "release", "path": ".github/workflows/desktop-release.yml",
            "repository": {"full_name": REPO}, "head_repository": {"full_name": REPO},
            "head_branch": BETA, "head_sha": "a" * 40,
        }
        self.build = {"name": "build", "status": "completed", "conclusion": "success",
                      "run_id": 42, "run_attempt": 1}
        self.jobs = [{**self.build, "name": "verify"}, self.build,
                     {**self.build, "name": "publish", "status": "in_progress", "conclusion": None}]
        self.artifact = {"id": 101, "name": f"{BETA}-1", "expired": False,
                         "workflow_run": {"id": 42, "head_branch": BETA, "head_sha": "a" * 40}}

    def test_beta_and_production(self):
        for tag in (BETA, PROD):
            with self.subTest(tag=tag):
                run = {**self.run, "head_branch": tag}
                origin = {**self.artifact["workflow_run"], "head_branch": tag}
                artifact = {**self.artifact, "name": f"{tag}-1", "workflow_run": origin}
                self.assertIsNone(source.validate(run, self.jobs, artifact, 1))

    def test_publish_retry_keeps_the_successful_build_attempt(self):
        self.run["run_attempt"] = 2
        self.jobs[-1]["run_attempt"] = 2
        self.assertIsNone(source.validate(self.run, self.jobs, self.artifact, 2))
        with self.assertRaises(SystemExit):
            source.validate(self.run, self.jobs, self.artifact, 1)
        with self.assertRaises(SystemExit):
            source.validate(self.run, self.jobs, {**self.artifact, "name": f"{BETA}-2"}, 2)

    def test_rebuild_rejects_the_previous_artifact(self):
        self.run["run_attempt"] = 2
        for job in self.jobs:
            job["run_attempt"] = 2
        with self.assertRaises(SystemExit):
            source.validate(self.run, self.jobs, self.artifact, 2)
        artifact = {**self.artifact, "name": f"{BETA}-2"}
        self.assertIsNone(source.validate(self.run, self.jobs, artifact, 2))

    def test_only_active_desktop_releases_in_this_repository(self):
        for fields in ({"status": "completed"}, {"status": "queued"}, {"event": "push"},
                       {"path": ".github/workflows/server-prod.yml"},
                       {"repository": {"full_name": "fork/r6"}},
                       {"head_repository": {"full_name": "fork/r6"}}, {"head_repository": None}):
            with self.subTest(fields=fields), self.assertRaises(SystemExit):
                source.validate({**self.run, **fields}, self.jobs, self.artifact, 1)

    def test_completed_parent_or_failed_rebuild_blocks_publication(self):
        with self.assertRaises(SystemExit):
            source.validate(self.run, self.jobs[:-1], self.artifact, 1)
        jobs = [*self.jobs, {**self.build, "run_attempt": 2, "conclusion": "failure"},
                {**self.jobs[-1], "run_attempt": 2}]
        with self.assertRaises(SystemExit):
            source.validate({**self.run, "run_attempt": 2}, jobs, self.artifact, 2)

    def test_invalid_tag_even_with_matching_artifact(self):
        for tag in ("main", "server-v0.1.2", f"{PROD}-beta.0"):
            run = {**self.run, "head_branch": tag}
            origin = {**self.artifact["workflow_run"], "head_branch": tag}
            artifact = {**self.artifact, "name": f"{tag}-1", "workflow_run": origin}
            with self.subTest(tag=tag), self.assertRaises(SystemExit):
                source.validate(run, self.jobs, artifact, 1)

    def test_successful_verify_cannot_replace_successful_build(self):
        for fields in ({"name": "other"}, {"conclusion": "failure"}, {"conclusion": "cancelled"},
                       {"status": "in_progress", "conclusion": None}):
            jobs = [self.jobs[0], {**self.build, **fields}, self.jobs[-1]]
            with self.subTest(fields=fields), self.assertRaises(SystemExit):
                source.validate(self.run, jobs, self.artifact, 1)

    def test_ambiguous_or_out_of_range_build_attempts(self):
        with self.assertRaises(SystemExit):
            source.validate(self.run, [*self.jobs, self.build], self.artifact, 1)
        for attempt in (0, 2):
            artifact = {**self.artifact, "name": f"{BETA}-{attempt}"}
            with self.subTest(attempt=attempt), self.assertRaises(SystemExit):
                source.validate(self.run, [{**self.build, "run_attempt": attempt}], artifact, 1)

    def test_expired_unrelated_or_misnamed_artifacts(self):
        for fields in ({"expired": True}, {"workflow_run": {"id": 43}}, {"name": f"{PROD}-1"},
                       {"name": f"{BETA}-1-extra"}):
            with self.subTest(fields=fields), self.assertRaises(SystemExit):
                source.validate(self.run, self.jobs, {**self.artifact, **fields}, 1)

    def test_main_requires_original_dispatch_and_unchanged_release(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "output"
            self.enterContext(patch.dict(os.environ, {
                "GITHUB_ACTOR": "github-actions[bot]", "GITHUB_REPOSITORY": REPO, "GITHUB_REF": "refs/heads/main",
                "GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_RUN_ATTEMPT": "1",
                "SOURCE_RUN": "42", "SOURCE_ATTEMPT": "1", "ARTIFACT_ID": "101",
                "RELEASE_ID": "12", "GITHUB_OUTPUT": str(output),
            }, clear=True))
            release = {"id": 12, "tag_name": BETA, "draft": False, "prerelease": True}
            self.enterContext(patch("source.git", return_value=[self.run["head_sha"]]))
            api = self.enterContext(patch("source.api"))
            for fields in ({"GITHUB_ACTOR": "other"}, {"GITHUB_REF": "refs/heads/dev"}, {"GITHUB_RUN_ATTEMPT": "2"},
                           {"GITHUB_EVENT_NAME": "push"}, {"SOURCE_RUN": "0"}, {"ARTIFACT_ID": "1/2"}):
                with self.subTest(fields=fields), patch.dict(os.environ, fields), self.assertRaises(SystemExit):
                    source.main()
            api.assert_not_called()
            api.side_effect = [self.run, [{"jobs": self.jobs}], self.artifact, {**release, "id": 13}]
            with self.assertRaises(SystemExit):
                source.main()
            self.assertFalse(output.exists())
            api.side_effect = [self.run, [{"jobs": self.jobs}], self.artifact, release]
            source.main()
            self.assertEqual(output.read_text(), f"tag={BETA}\nbuild=8\nbeta_tag=\n")


if __name__ == "__main__":
    unittest.main()
