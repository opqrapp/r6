# /// script
# requires-python = ">=3.11"
# dependencies = ["exedev==0.7.0", "httpx>=0.27,<1"]
# ///
"""Manage the two r6 VMs with workkit or deploy from GitHub Actions."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys

import exedev
import httpx
from release import expect, backup, record_handoff, release, verify, test_beta

WORKKIT = Path.home() / "prjs/personal/workkit/workkit"
KEYS = ("EXE_TOKEN", "EXE_VM_TOKEN", "R6_PROBE_TOKEN")


def workkit(*args, value=None):
    # Do not inherit credentials from a parent fnox shell or pass secrets as arguments.
    env = {k: v for k, v in os.environ.items() if k not in KEYS}
    result = subprocess.run([WORKKIT, "env", *args], env=env, capture_output=True,
                            input=value, text=True, timeout=60)
    if result.returncode:
        raise SystemExit("workkit의 r6 환경과 fnox 복호화를 확인하세요.")
    return result.stdout


def credentials(channel):
    keys = KEYS[:1] if channel == "infra" else KEYS[1:]
    data = workkit("run", "r6", "-e", channel, "--", sys.executable, "-I", "-c",
                   "import json,os,sys;print(json.dumps([os.getenv(k) for k in sys.argv[1:]]))",
                   *keys)
    return json.loads(data)


def target_vm(client, channel, create, visibility):
    name = f"r6-{channel}"
    tag = f"r6-sync-{channel}"
    try:
        vm = client.vm(name)
    except exedev.NotFoundError:
        if not create:
            raise SystemExit(f"{name} VM이 없습니다. 먼저 server.sh {channel} init을 실행하세요.")
        vm = client.new(name=name, tags=[tag], wait_until="created", keep_on_failure=True)
    if vm.name != name or tag not in vm.tags or vm.https_url.rstrip("/") != f"https://{name}.exe.xyz":
        raise SystemExit(f"{name}의 주소나 {tag} 태그가 다릅니다. 기존 VM을 변경하지 않습니다.")
    route = vm.share.show()
    if visibility not in ("private", "public") or route["status"] != visibility:
        raise SystemExit("VM의 예상 공개 상태와 실제 상태가 다릅니다.")
    if create and visibility != "private":
        raise SystemExit("최초 초기화는 비공개 VM에서만 수행하세요.")
    if create and route["port"] != 8787:
        vm.share.port(8787)
        route = vm.share.show()
    if (route["status"], route["port"]) != (visibility, 8787):
        raise SystemExit("VM의 HTTPS 공개 상태와 포트 설정을 확인하세요.")
    return vm


def run(client, channel, action, *, ci_tokens=None, feedback=None, visibility="private"):
    if action in ("init", "transition") and visibility != "private":
        raise SystemExit("최초 설치와 전환은 비공개 VM에서만 가능합니다.")
    vm = target_vm(client, channel, action == "init", visibility)
    print(f"{channel} · {vm.https_url}", flush=True)
    if action == "status":
        for unit in ("r6-sync.socket", "r6-sync.service"):
            state = vm.run(["systemctl", "is-active", unit])
            print(unit, state.stdout.strip())
            if state.exit_code != 0:
                raise SystemExit(f"{unit} 실행 상태를 확인하세요.")
        return
    if action == "logs":
        print(vm.run("sudo journalctl -u r6-sync.service -u r6-sync.socket -n 60 --no-pager", check=True).stdout)
        return
    if action == "backup":
        print(backup(vm, channel))
        return
    proxy, token = credentials(channel) if ci_tokens is None else ci_tokens
    if not token or not re.fullmatch("[a-f0-9]{64}", token):
        raise SystemExit(f"r6/{channel}의 R6_PROBE_TOKEN을 확인하세요.")
    if action == "init" and not proxy:
        # SDK 0.7's typed method does not yet expose --ports.
        proxy = client.exec(f"ssh-key generate-api-key --vm={vm.name} --ports=8787 "
                            f"--label=r6-sync-{channel} --exp=1y")["token"]
        if not proxy or not proxy.isascii() or not proxy.isprintable() or " " in proxy:
            raise SystemExit("VM 토큰 응답을 확인하세요.")
        workkit("set", "r6", "EXE_VM_TOKEN", "-e", channel, value=proxy + "\n")
        if credentials(channel) != [proxy, token]:
            raise SystemExit("인증 정보 저장 검증에 실패했습니다.")
    if visibility == "public":
        proxy = None
    elif not proxy:
        raise SystemExit(f"server.sh {channel} init으로 VM 접속 토큰을 준비하세요.")
    if action == "init":
        print("비공개 8787 포트와 workkit 인증 정보를 확인했습니다.")
        return
    if action == "exercise" and channel != "beta":
        raise SystemExit("시험 데이터는 beta에서만 생성할 수 있습니다.")
    if action in ("deploy", "transition"):
        # The standalone daily backup only ships server.py and release.py.
        from handoff import deploy
        if ci_tokens is not None:
            if feedback is None:
                raise SystemExit("CI 피드백 설정을 확인하세요.")
            # The installer can rotate the token. CI must authenticate with the existing one.
            with httpx.Client(base_url=vm.https_url, timeout=45, follow_redirects=False) as http:
                verify(http, proxy, token)
        bundle, digest = release(channel, ci=ci_tokens is not None)
        if action == "transition":
            deploy(vm, bundle, proxy, token, transition=True)
        elif ci_tokens is not None:
            deploy(vm, bundle, proxy, token, feedback=feedback)
        else:
            deploy(vm, bundle, proxy, token)
    with httpx.Client(base_url=vm.https_url, timeout=45, follow_redirects=False) as http:
        verify(http, proxy, token)
        if action == "bandwidth":
            usage = expect(http.get("/internal/status?attachments=1"), 200).json()
            routes = usage["routes"]
            for label, names in (("클라이언트", ("workspace", "personal", "published", "snapshots")),
                                 ("R2", ("r2Put", "r2Get"))):
                sent = sum(routes[name]["sentBytes"] for name in names)
                received = sum(routes[name]["receivedBytes"] for name in names)
                print(f"{label} · 서버 송신 {sent / 2**20:,.2f} MiB · 서버 수신 {received / 2**20:,.2f} MiB")
            print(json.dumps(usage, indent=2))
            return
        if action == "exercise":
            from beta_login import exercise_session
            with exercise_session(http):
                test_beta(http, vm)
    if action in ("deploy", "transition"):
        if channel == "beta" and ci_tokens is None:
            record_handoff(digest)
        print(f"배포 및 인증 검사 통과 · {digest}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("channel", choices=("beta", "prod"))
    parser.add_argument("action", choices=("init", "transition", "deploy", "status", "logs", "verify", "bandwidth", "backup", "exercise"))
    parser.add_argument("--visibility", choices=("private", "public"), default="private")
    args = parser.parse_args()
    os.umask(0o077)
    actions = os.getenv("GITHUB_ACTIONS") == "true"
    target = os.getenv("R6_CI_DEPLOY")
    ci_tokens = None
    feedback = None
    if actions or target is not None:
        if not actions or args.action != "deploy" or target != args.channel:
            raise SystemExit("GitHub Actions의 R6_CI_DEPLOY와 배포 명령을 확인하세요.")
        # Keep credentials out of the Go build and other subprocesses.
        token, proxy, probe = (os.environ.pop(key, "") for key in KEYS)
        from feedback import read_feedback
        feedback = read_feedback(args.channel)
        args.visibility = os.getenv("R6_VM_VISIBILITY")
        if args.visibility not in ("private", "public"):
            raise SystemExit("GitHub 환경의 R6_VM_VISIBILITY를 확인하세요.")
        required = (token, probe) if args.visibility == "public" else (token, proxy, probe)
        if not all(re.fullmatch("[!-~]+", value) for value in required):
            raise SystemExit("GitHub 환경의 EXE_TOKEN, EXE_VM_TOKEN, R6_PROBE_TOKEN을 확인하세요.")
        ci_tokens = (proxy, probe)
    else:
        (token,) = credentials("infra")
        if not token:
            raise SystemExit("workkit r6/infra에서 EXE_TOKEN을 등록하세요.")
    with exedev.Client(token=token) as client:
        run(client, args.channel, args.action, ci_tokens=ci_tokens, feedback=feedback, visibility=args.visibility)


if __name__ == "__main__":
    try:
        main()
    except exedev.CommandError as error:
        sys.exit(f"VM 명령 실패 (종료 코드 {error.result.exit_code}). 서비스 상태와 로그를 확인하세요.")
    except exedev.APIError as error:
        sys.exit(f"exe.dev API 오류 {error.status} ({error.operation}). 토큰 권한과 VM 상태를 확인하세요.")
    except (exedev.ExeError, httpx.HTTPError, subprocess.SubprocessError, OSError, ValueError, KeyError) as error:
        sys.exit(f"서버 작업 실패 ({type(error).__name__}). 인증 정보와 네트워크, 설치 환경을 확인하세요.")
