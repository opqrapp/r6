import io
import json
import os
import runpy
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch


main = runpy.run_path(str(Path(__file__).with_name("run-headless.py")))["main"]


class HeadlessTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        home = Path(temporary.name)
        self.skills = home / ".agents/skills"
        self.local = home / "repo/.agents/skills"
        patches = [
            patch.dict(os.environ, HOME=str(home), CODEX_HOME=str(home / ".codex")),
            patch.dict(main.__globals__, PROJECT_SKILLS=self.local),
            patch("sys.stderr", new_callable=io.StringIO),
            patch("subprocess.Popen"),
        ]
        for context in patches:
            self.launch = context.start()
            self.addCleanup(context.stop)

    def write_skill(self, root, name, body):
        directory = root / name
        directory.mkdir(parents=True)
        (directory / "SKILL.md").write_text(body, encoding="utf-8")

    @staticmethod
    def options(effort, model="claude-opus-5.5"):
        return [
            {"id": "model", "currentValue": model},
            {"id": "effortLevel", "currentValue": effort},
        ]

    def invoke(self, effort, *args, during=()):
        process = self.launch.return_value.__enter__.return_value
        process.stdin = io.StringIO()
        options = self.options(effort)
        results = [
            {}, {"sessionId": "s", "configOptions": options},
            {"configOptions": options}, {"stopReason": "end_turn"},
        ]
        events = [{"id": i, "result": result} for i, result in enumerate(results, 1)]
        events[3:3] = during  # Kiro updates that arrive while the prompt runs.
        process.stdout = io.StringIO("".join(json.dumps(event) + "\n" for event in events))
        with patch("sys.argv", ["run-headless.py", *args, "--", "요청"]):
            status = main()
        return status, [json.loads(line) for line in process.stdin.getvalue().splitlines()]

    def test_project_first_and_global_fallback(self):
        self.write_skill(self.local, "one", "프로젝트 지침")
        self.write_skill(self.skills, "one", "무시할 지침")
        self.write_skill(self.skills, "two", "두 번째 지침")
        status, messages = self.invoke("xhigh", "--skill", "one", "--skill", "two")
        self.assertEqual(status, 0)
        self.assertEqual(messages[2]["params"]["value"], "xhigh")
        prompt = messages[3]["params"]["prompt"][0]["text"]
        self.assertNotIn("무시할 지침", prompt)
        self.assertLess(prompt.index("프로젝트 지침"), prompt.index("두 번째 지침"))
        self.assertTrue(prompt.endswith("요청"))

    def test_invalid_skill_stops_before_launch(self):
        self.write_skill(self.local, "empty", " ")
        for name in ("missing", "../outside", "empty"):
            with self.subTest(name=name):
                self.assertEqual(self.invoke("xhigh", "--skill", name), (1, []))
                self.launch.assert_not_called()

    def test_high_effort_succeeds(self):
        status, messages = self.invoke("high", "--effort", "high")
        self.assertEqual(status, 0)
        self.assertEqual(messages[2]["params"]["value"], "high")
        self.assertEqual(messages[3]["method"], "session/prompt")
        self.assertIn("with effort high", sys.stderr.getvalue())

    def test_wrong_effort_stops_before_prompt(self):
        for reported, args in (("high", ()), ("xhigh", ("--effort", "high"))):
            with self.subTest(reported=reported):
                status, messages = self.invoke(reported, *args)
                self.assertEqual(status, 1)
                self.assertNotIn("session/prompt", [m["method"] for m in messages])

    def test_config_change_during_prompt_fails(self):
        for model, effort in (("claude-opus-5.5", "high"), ("other", "xhigh")):
            with self.subTest(model=model, effort=effort):
                update = {"method": "session/update", "params": {"update": {
                    "sessionUpdate": "config_option_update", "configOptions": self.options(effort, model),
                }}}
                status, messages = self.invoke("xhigh", during=[update])
                self.assertEqual(status, 1)
                self.assertEqual(messages[-1]["method"], "session/prompt")


if __name__ == "__main__":
    unittest.main()
