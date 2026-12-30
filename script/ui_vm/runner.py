"""Stage a single, isolated UI check while holding the cross-worktree queue."""
import argparse
from pathlib import Path
import shutil
import subprocess as sp
import sys
import tempfile
import time

from . import session

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
MOUNT = "/Volumes/My Shared Files/r6-ui"
GUEST = r'''
set -euo pipefail
dir=$(mktemp -d "$HOME/r6-ui.XXXXXXXX")
trap 'find "$dir" -depth -delete' EXIT
/usr/bin/ditto "$1" "$dir"
cd -P "$dir"
shift
if [[ $1 == app ]]; then
    codesign --verify --deep --strict Dev.app
    ./verify app
else
    /bin/bash run.sh "$@"
fi
'''


def verifier():
    source = HERE / "verify.m"
    target = ROOT / ".build/ui-vm/verify"
    target.parent.mkdir(parents=True, exist_ok=True)
    if not target.exists() or target.stat().st_mtime_ns < source.stat().st_mtime_ns:
        with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
            binary = Path(tmp) / "verify"
            sp.run(["xcrun", "clang", "-fobjc-arc", "-target", "arm64-apple-macos15.0",
                    "-framework", "AppKit", "-framework", "SystemConfiguration",
                    source, "-o", binary], check=True, timeout=120)
            binary.replace(target)
    return target


def wait_for_gui(mount):
    deadline = time.monotonic() + 120
    error = ""
    while session.owned() and time.monotonic() < deadline:
        try:
            session.tart("exec", session.VM, f"{mount}/verify", "ready", timeout=5, capture_output=True)
            return
        except sp.CalledProcessError as exc:
            error = exc.stderr.strip()
        except sp.TimeoutExpired:
            pass
        time.sleep(1)
    raise RuntimeError(f"UI VM 화면을 확인하지 못했습니다. {session.HOME / 'session.log'}\n{error}")


def execute(mode, args):
    bundle = args if mode == "app" else []
    # The queue lock protects this directory even if a previous client was killed.
    for stale in session.SHARE.glob("run-*"):
        if stale.is_dir() and not stale.is_symlink():
            shutil.rmtree(stale)
    with tempfile.TemporaryDirectory(prefix="run-", dir=session.SHARE) as folder:
        sp.run(["/bin/bash", HERE / "payload.sh", mode, folder, *bundle],
               check=True, cwd=ROOT, timeout=60)
        shutil.copy(verifier(), Path(folder) / "verify")
        mount = f"{MOUNT}/{Path(folder).name}"
        busy = session.HOME / "busy"
        busy.touch()
        try:
            wait_for_gui(mount)
            print(f"UI 검증 VM · {mode}", flush=True)
            session.tart("exec", session.VM, "/bin/bash", "-c", GUEST, "r6-ui", mount,
                         mode, *([] if bundle else args), timeout=3600)
        except BaseException:
            # Loss of a host client is not evidence that the guest job has finished.
            session.stop()
            raise
        busy.unlink()


def run(mode, args):
    session.HOME.mkdir(mode=0o700, parents=True, exist_ok=True)
    if mode == "status":
        states = session.machines()
        print(f"UI VM · {states.get(session.VM, '미실행')} · 원본 {'있음' if session.BASE in states else '없음'}")
        return
    with session.lock("queue.lock", wait=mode not in ("start", "stop")) as queue:
        if queue is None:
            if mode == "stop":
                raise RuntimeError("다른 검증이 진행 중입니다. 끝난 뒤 다시 시도하세요.")
            return  # Another checkout is busy. Its build can overlap ours.
        if mode == "setup":
            return session.setup()
        if mode == "stop":
            return session.stop()
        if (session.HOME / "busy").exists():
            session.stop()
        session.start()
        try:
            if mode != "start":
                execute(mode, args)
        finally:
            (session.HOME / "last-use").touch()


def main():
    parser = argparse.ArgumentParser(description="로컬에서 빌드한 UI 검사를 전용 macOS VM에서 실행합니다.")
    parser.add_argument("mode", choices=("setup", "start", "status", "stop", "checks", "audit", "app"))
    parser.add_argument("args", nargs=argparse.REMAINDER)
    options = parser.parse_args()
    if options.mode == "app" and len(options.args) != 1:
        parser.error("app에는 검증용 앱 번들 경로 한 개가 필요합니다.")
    if options.mode in ("setup", "start", "status", "stop") and options.args:
        parser.error("관리 명령은 추가 인수 없이 실행하세요.")
    try:
        run(options.mode, options.args)
    except sp.CalledProcessError as error:
        if error.stderr:
            print(error.stderr, file=sys.stderr)
        sys.exit(error.returncode if error.returncode > 0 else 1)
    except (OSError, RuntimeError, ValueError, sp.TimeoutExpired) as error:
        sys.exit(f"UI VM 실행 실패 · {error}")
