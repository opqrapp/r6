import argparse
import json
import os
import re
import signal
import subprocess
import sys
from pathlib import Path


MODEL = "claude-opus-5.5"
EFFORT = "xhigh"
EFFORTS = ("high", "xhigh")


PROJECT_SKILLS = Path(__file__).resolve().parents[2]
ROOT = PROJECT_SKILLS.parents[1]


def build_prompt(names, prompt):
    codex_home = Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex")
    roots = (PROJECT_SKILLS, Path.home() / ".agents/skills", codex_home / "skills")
    sections = []
    for name in dict.fromkeys(names):
        if not re.fullmatch(r"[a-z0-9][a-z0-9-]*", name):
            raise ValueError(f"Invalid skill name: {name}")
        for root in roots:
            directory = root / name
            if not directory.exists():
                continue
            path = directory / "SKILL.md"
            content = path.read_text(encoding="utf-8")
            if not content.strip():
                raise ValueError(f"Empty skill: {path}")
            sections.append(f"Apply the following skill from {path}\n{content}")
            break
        else:
            raise ValueError(f"Skill not found: {name}")
    if not sections:
        return prompt
    return "\n\n".join([*sections, f"Task\n{prompt}"])


def run_kiro(process, prompt, effort=EFFORT):
    assert effort in EFFORTS, f"Unsupported effort: {effort}"
    config = {}
    expected_config = {"model": MODEL, "effortLevel": effort}
    prompting = False
    wrote_text = False

    def send(message):
        process.stdin.write(json.dumps({"jsonrpc": "2.0", **message}) + "\n")
        process.stdin.flush()

    def read_config(options):
        return {
            option["id"]: option.get("currentValue")
            for option in options
            if option["id"] in expected_config
        }

    def receive():
        nonlocal config, wrote_text
        line = process.stdout.readline()
        if not line:
            raise RuntimeError("Kiro closed the ACP connection before completing the request")
        event = json.loads(line)

        if event.get("method") == "session/update":
            update = event["params"]["update"]
            if update["sessionUpdate"] == "config_option_update":
                config = read_config(update["configOptions"])
                if prompting and config != expected_config:
                    raise RuntimeError(f"Kiro session configuration changed to {config}, expected {expected_config}")
            elif update["sessionUpdate"] == "agent_message_chunk":
                content = update["content"]
                if content["type"] == "text":
                    print(content["text"], end="", flush=True)
                    wrote_text = True
        elif "method" in event and "id" in event:
            method = event["method"]
            if method == "session/request_permission":
                params = event["params"]
                tool = params.get("toolCall", {}).get("title", "tool")
                print(f"Kiro permission required for {tool}. Skipping this call.", file=sys.stderr)
                outcome = {"outcome": "cancelled"}
                for option in params["options"]:
                    if option["kind"] == "reject_once":
                        outcome = {"outcome": "selected", "optionId": option["optionId"]}
                        break
                send({"id": event["id"], "result": {"outcome": outcome}})
            else:
                send({"id": event["id"], "error": {"code": -32601, "message": f"Unsupported ACP request: {method}"}})
        return event

    def request(request_id, method, params):
        send({"id": request_id, "method": method, "params": params})
        while True:
            event = receive()
            if event.get("id") != request_id or "method" in event:
                continue
            if "error" in event:
                raise RuntimeError(f"{method}: {event['error']['message']}")
            return event["result"]

    def startup_timeout(_signal, _frame):
        raise TimeoutError(f"Kiro did not confirm {MODEL} with effort {effort} within 30 seconds (last seen: {config})")

    signal.signal(signal.SIGALRM, startup_timeout)
    signal.alarm(30)
    try:
        request(1, "initialize", {"protocolVersion": 1, "clientCapabilities": {}})
        session = request(2, "session/new", {
            "cwd": str(ROOT),
            "mcpServers": [],
            "_meta": {"kiro": {"modelId": MODEL}},
        })
        session_id = session["sessionId"]
        initial_config = read_config(session.get("configOptions", []))
        if "effortLevel" in initial_config or not config:
            config = initial_config
        # Kiro can announce the model before its effort options arrive.
        while config.get("model") != MODEL or "effortLevel" not in config:
            receive()
        settings = request(3, "session/set_config_option", {
            "sessionId": session_id, "configId": "effortLevel", "value": effort,
        })
        config = read_config(settings.get("configOptions", []))
        if config != expected_config:
            raise RuntimeError(f"Kiro returned {config}, expected {expected_config}")
    finally:
        signal.alarm(0)

    print(f"Kiro confirmed {MODEL} with effort {effort}", file=sys.stderr)
    prompting = True
    try:
        result = request(4, "session/prompt", {
            "sessionId": session_id,
            "prompt": [{"type": "text", "text": prompt}],
        })
    finally:
        if wrote_text:
            print()
    if result.get("stopReason") != "end_turn":
        raise RuntimeError(f"Kiro stopped with reason {result.get('stopReason')}")


def main():
    parser = argparse.ArgumentParser(description="Run a Kiro V3 prompt with Claude Opus 5.5 at high or xhigh effort.")
    parser.add_argument("--skill", action="append", default=[], help="Skill name (repeatable)")
    parser.add_argument("--effort", choices=EFFORTS, default=EFFORT, help=f"Reasoning effort (default: {EFFORT})")
    parser.add_argument("prompt")
    args = parser.parse_args()
    if not args.prompt.strip():
        parser.error("prompt must not be empty")

    try:
        prompt = build_prompt(args.skill, args.prompt)
        with subprocess.Popen(
            ["kiro-cli", "acp", "--agent-engine", "v3"],
            cwd=ROOT, stdin=subprocess.PIPE, stdout=subprocess.PIPE, encoding="utf-8",
        ) as process:
            try:
                run_kiro(process, prompt, args.effort)
            finally:
                if process.poll() is None:
                    process.terminate()
    except (OSError, RuntimeError, ValueError) as error:
        print(f"Kiro: {error}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130
    return 0


if __name__ == "__main__":
    sys.exit(main())
