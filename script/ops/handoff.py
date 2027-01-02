"""Check the listener and the running executable across a service restart."""
from concurrent.futures import ThreadPoolExecutor
import hashlib
import re
from threading import Event
import time
from typing import NamedTuple

import httpx

from release import expect, staged


class Running(NamedTuple):
    socket: str
    service: str
    binary: str


def running(vm):
    result = vm.run("""
        set -e
        if systemctl is-active --quiet r6-sync.socket; then
            systemctl is-active --quiet r6-sync.service
            systemctl show --value -p InvocationID r6-sync.socket r6-sync.service
            pid=$(systemctl show --value -p MainPID r6-sync.service)
            sudo -n sha256sum "/proc/$pid/exe"
        else
            echo inactive
        fi
    """, check=True)
    if result.stdout.strip() == "inactive":
        return None
    fields = result.stdout.split()
    if (len(fields) != 4 or not all(re.fullmatch("[0-9a-f]{32}", i) for i in fields[:2])
            or not re.fullmatch("[0-9a-f]{64}", fields[2])):
        raise SystemExit("소켓과 서버의 실행 정보를 확인할 수 없습니다.")
    return Running(*fields[:3])


def activate(vm, stage, before, binary, *, transition=False, feedback=False):
    mode = "transition" if transition else "handoff"
    channel = vm.name.removeprefix("r6-")
    if channel not in ("beta", "prod"):
        raise SystemExit("서버 채널을 확인하세요.")
    command = ["sudo", "-n", "bash", "install.sh", channel, mode]
    if feedback:
        command.append("feedback")
    result = vm.run(command, cwd=stage, timeout=3600 if transition else 300)
    if result.exit_code == 75:
        raise SystemExit("전송 중이거나 상태를 확인할 수 없어 배포를 보류했습니다. 기존 서버를 유지합니다.")
    if result.exit_code != 0:
        raise SystemExit(f"설치 실패 (종료 코드 {result.exit_code}). 서버 상태와 로그를 확인하세요.")
    after = running(vm)
    if result.stdout.strip() != f"installed {mode}" or not after or after.binary != binary:
        raise SystemExit("설치한 서버와 실행 중인 서버가 다릅니다.")
    if not transition and before and (after.socket != before.socket or after.service == before.service):
        raise SystemExit("기존 소켓을 유지한 서버 교체를 확인하지 못했습니다.")
    return after


def observe(http, switch):
    path = "/internal/status"
    done = Event()

    def head():
        start = time.monotonic()
        expect(http.head(path, timeout=5), 204)
        if time.monotonic() - start > 5:
            raise SystemExit("서버 교체 중 응답이 5초를 넘었습니다.")

    def monitor():
        while not done.is_set():
            head()
            done.wait(0.2)

    with ThreadPoolExecutor(max_workers=2) as pool:
        poll = pool.submit(http.get, path + "?wait=20", timeout=35)
        head()
        if poll.done():
            poll.result()
            raise SystemExit("교체 전에 대기 조회가 끝나 소켓 인계를 확인할 수 없습니다.")
        checks = pool.submit(monitor)
        try:
            switch()
        finally:
            done.set()
        checks.result()
        head()
        if expect(poll.result(), 200).json() != {"events": [], "hasMore": False}:
            raise SystemExit("서버 교체 중 대기 조회 결과가 다릅니다.")


def token_changed(vm, stage):
    result = vm.run("{ printf 'R6_PROBE_TOKEN='; cat token; } | sudo -n cmp -s - /etc/r6-sync.env",
                    cwd=stage)
    if result.exit_code not in (0, 1):
        raise SystemExit("현재 서버 설정을 확인할 수 없습니다.")
    return result.exit_code == 1


def deploy(vm, bundle, proxy, token, *, transition=False, feedback=None):
    if vm.name not in ("r6-beta", "r6-prod"):
        raise SystemExit("배포 대상 VM을 확인하세요.")
    binary = hashlib.sha256(bundle["r6-server"]).hexdigest()
    with staged(vm, bundle, token, feedback=feedback) as stage:
        if transition:
            before = activate(vm, stage, None, binary, transition=True)
        else:
            before = running(vm)
            if not before:
                raise SystemExit("기존 인증 서버를 확인할 수 없습니다. 비공개 전환 상태를 확인하세요.")
        if vm.name == "r6-prod":
            if not transition:
                activate(vm, stage, before, binary, feedback=feedback is not None)
            return
        # Bootstrapping or changing credentials needs a second, observable restart.
        if not transition and token_changed(vm, stage):
            before = activate(vm, stage, before, binary, feedback=feedback is not None)
        headers = {"Authorization": "Bearer " + token}
        if proxy:
            headers["X-Exedev-Authorization"] = "Bearer " + proxy
        with httpx.Client(base_url=vm.https_url, headers=headers, follow_redirects=False) as http:
            observe(http, lambda: activate(vm, stage, before, binary, feedback=feedback is not None))
        print("베타 소켓 인계와 HTTPS 연속 요청 검사 통과")
