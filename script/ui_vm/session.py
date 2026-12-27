"""One user, one test desktop. The release runner uses a different Tart home."""
from contextlib import contextmanager
import fcntl
import json
import os
from pathlib import Path
import shutil
import subprocess as sp
import sys
import tempfile
import time

HOME = Path.home() / "Library/Application Support/r6-ui-vm"
SHARE = HOME / "input"
VM = "r6-ui"
BASE = "tahoe"
IDLE = 600
# A known public image may already be cached on developer machines.
CACHED_IMAGE = (Path.home() / ".tart/cache/OCIs/ghcr.io/cirruslabs/macos-tahoe-xcode"
                / "sha256:923c98d32e40ffadb6e6815a9722124b7a57bdf7d7763a708a2b28d1970831bd")
IMAGE = "ghcr.io/cirruslabs/macos-tahoe-base:latest"


def environment():
    # In particular, do not keep fnox credentials in a long-lived child.
    env = {k: os.environ[k] for k in ("HOME", "USER", "LOGNAME", "TMPDIR") if k in os.environ}
    return dict(env, PATH="/usr/bin:/bin:/usr/sbin:/sbin", LANG="en_US.UTF-8",
                TART_HOME=str(HOME), TART_NO_AUTO_PRUNE="1")


def executable():
    bundled = Path.home() / "Library/Application Support/r6-runner/bin/tart"
    path = str(bundled) if bundled.is_file() else shutil.which("tart")
    if not path:
        raise RuntimeError("Tart가 필요합니다. docs/ui-vm.md를 확인하세요.")
    return os.path.abspath(path)


def tart(*args, timeout=60, binary=None, **options):
    return sp.run([binary or executable(), *args], env=environment(), stdin=sp.DEVNULL,
                  timeout=timeout, text=True, check=True, **options)


def machines():
    output = tart("list", "--source", "local", "--format", "json", capture_output=True)
    return {row["Name"]: row["State"] for row in json.loads(output.stdout)}


@contextmanager
def lock(name, wait=True):
    # Never unlink a lock file. Checkouts, including those in other repos, share its inode.
    with (HOME / name).open("a") as file:
        try:
            fcntl.flock(file, fcntl.LOCK_EX if wait else fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            yield None
        else:
            yield file


def setup():
    if BASE in machines():
        print("UI 검사용 macOS 원본이 준비되어 있습니다.")
        return
    if CACHED_IMAGE.is_dir():
        # Copy only the public, immutable image. Do not open any existing worker.
        files = [CACHED_IMAGE / name for name in ("config.json", "nvram.bin", "disk.img")]
        target = HOME / "vms" / BASE
        target.parent.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(dir=HOME) as tmp:
            stage = Path(tmp) / BASE
            stage.mkdir()
            sp.run(["/bin/cp", "-c", *files, stage], check=True, timeout=120)
            stage.rename(target)
    else:
        print(f"macOS 이미지 다운로드 · {IMAGE}", flush=True)
        tart("clone", IMAGE, BASE, timeout=3600)
    print("UI 검사용 macOS 원본 준비 완료")


def owned():
    with lock("owner.lock", wait=False) as owner:
        return owner is None


def start():
    # The lifetime lock is handed to the supervisor before the queue lock is released.
    with lock("owner.lock", wait=False) as owner:
        if owner is None:
            return
        states = machines()
        if BASE not in states:
            raise RuntimeError("먼저 ./script/ui-vm setup 을 실행하세요.")
        if VM in states:
            if states[VM] != "stopped":
                raise RuntimeError("관리 중인 세션이 없습니다. ./script/ui-vm stop 후 다시 시도하세요.")
            tart("delete", VM)
        tart("clone", BASE, VM)
        tart("set", VM, "--cpu", "2", "--memory", "4096", "--display", "1920x1080",
             "--no-display-refit", "--random-mac")
        SHARE.mkdir(exist_ok=True)
        (HOME / "last-use").touch()
        with (HOME / "session.log").open("w") as log:
            sp.Popen([sys.executable, str(Path(__file__).resolve()), executable(), str(owner.fileno())],
                     pass_fds=(owner.fileno(),), start_new_session=True,
                     cwd=HOME, env=environment(), stdin=sp.DEVNULL, stdout=log, stderr=sp.STDOUT)
        print("UI 검증 VM 시작 · 2 CPU · 4 GiB", flush=True)


def request_shutdown(binary=None):
    # On success the RPC connection often closes before shutdown returns.
    try:
        tart("exec", VM, "/usr/bin/sudo", "-n", "/sbin/shutdown", "-h", "now",
             binary=binary, timeout=10, capture_output=True)
    except (sp.CalledProcessError, sp.TimeoutExpired):
        pass


def stop():
    deadline = time.monotonic() + 90
    retry = 0
    while owned() or (states := machines()).get(VM) == "running":
        if time.monotonic() >= deadline:
            raise RuntimeError(f"UI VM 정상 종료를 확인할 수 없습니다. {HOME / 'session.log'}")
        if time.monotonic() >= retry:
            request_shutdown()
            retry = time.monotonic() + 10
        time.sleep(1)
    if VM in states:
        if states[VM] != "stopped":
            raise RuntimeError(f"UI VM 정상 종료를 확인할 수 없습니다. 현재 상태 {states[VM]} · {HOME / 'session.log'}")
        tart("delete", VM)
    (HOME / "busy").unlink(missing_ok=True)


def supervise(binary, owner_fd):
    command = [binary, "run", VM, "--no-graphics", "--no-clipboard", "--no-audio",
               "--net-host", f"--dir=r6-ui:{SHARE}:ro"]
    with sp.Popen(command) as process:
        while process.poll() is None:
            remaining = IDLE - (time.time() - (HOME / "last-use").stat().st_mtime)
            try:
                process.wait(timeout=max(1, remaining))
            except sp.TimeoutExpired:
                with lock("queue.lock", wait=False) as queue:
                    if queue is None or time.time() - (HOME / "last-use").stat().st_mtime < IDLE:
                        continue
                    request_shutdown(binary)
                    try:
                        process.wait(timeout=45)
                    except sp.TimeoutExpired:
                        print("UI VM 유휴 종료 대기 중", flush=True)
                        continue
                    # Release ownership before a queued check can request a fresh VM.
                    os.close(owner_fd)
                    return process.returncode
        return process.returncode


if __name__ == "__main__":
    sys.exit(supervise(sys.argv[1], int(sys.argv[2])))
