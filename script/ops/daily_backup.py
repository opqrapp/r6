"""Install a per-user LaunchAgent after a successful off-VM production backup."""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

from release import BACKUPS

LABEL = "com.opqrapp.r6.prod.backup"
AGENT = Path.home() / f"Library/LaunchAgents/{LABEL}.plist"


def settings(visibility):
    home = Path.home()
    log = str(BACKUPS / "daily.log")
    path = f"{home}/.local/share/mise/shims:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
    return {
        "Label": LABEL,
        "ProgramArguments": ["/usr/bin/env", "uv", "run", "--offline", "--script",
                             str(BACKUPS / "bin/server.py"), "prod", "backup", "--visibility", visibility],
        "StartCalendarInterval": {"Hour": 4, "Minute": 15},
        "EnvironmentVariables": {"PATH": path},
        "StandardOutPath": log,
        "StandardErrorPath": log,
    }


def main():
    os.umask(0o077)
    visibility = "public" if sys.argv[1:] == ["--install", "--public"] else "private"
    if sys.argv[1:] == ["--check"]:
        for mode in ("private", "public"):
            plistlib.loads(plistlib.dumps(settings(mode)))
        print("운영 백업 스케줄 검사 통과")
        return
    if sys.argv[1:] not in (["--install"], ["--install", "--public"]):
        raise SystemExit("daily_backup.py --check | --install [--public]")
    if not any((BACKUPS / "prod").glob("r6-sync-*.tar.gz")):
        raise SystemExit("먼저 server.sh prod backup을 실행해 주세요.")
    if AGENT.exists() and plistlib.loads(AGENT.read_bytes()).get("Label") != LABEL:
        raise SystemExit("기존 launchd 파일을 확인하세요.")
    # A worktree can be removed without breaking the job.
    folder = BACKUPS / "bin"
    folder.mkdir(exist_ok=True)
    for name in ("server.py", "release.py"):
        shutil.copyfile(Path(__file__).with_name(name), folder / name)
    AGENT.parent.mkdir(exist_ok=True)
    AGENT.write_bytes(plistlib.dumps(settings(visibility)))
    domain = f"gui/{os.getuid()}"
    if subprocess.run(["launchctl", "print", domain + "/" + LABEL], capture_output=True).returncode == 0:
        subprocess.run(["launchctl", "bootout", domain + "/" + LABEL], check=True)
    subprocess.run(["launchctl", "bootstrap", domain, AGENT], check=True)
    print("운영 VM 백업 예약 · 매일 04:15 ·", BACKUPS / "prod")


if __name__ == "__main__":
    main()
