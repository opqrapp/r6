"""Provision the VM's backup credentials once, outside the server's data and releases."""
import getpass
import os
from pathlib import Path
import re
import secrets
import sys
import tempfile

ENV = Path("/etc/r6-r2.env")


def validate(values, channel):
    if channel not in ("beta", "prod") or values["R2_BACKUP_BUCKET"] != f"r6-{channel}-backups":
        raise ValueError("채널과 R2 버킷 불일치")
    patterns = {
        "R2_ENDPOINT": r"https://[0-9a-f]{32}\.r2\.cloudflarestorage\.com",
        "R6_BACKUP_PREFIX": rf"r6/{channel}-[0-9a-f]{{32}}",
        "AWS_ACCESS_KEY_ID": r"[0-9a-f]{32}",
        "AWS_SECRET_ACCESS_KEY": r"[0-9a-f]{64}",
    }
    for name, pattern in patterns.items():
        if not re.fullmatch(pattern, values[name]):
            raise ValueError(f"{name} 형식 오류")


def configure(channel, path=ENV):
    if channel not in ("beta", "prod"):
        raise ValueError("서버 채널 오류")
    if path.is_symlink():
        raise ValueError("R2 설정 경로가 링크입니다.")
    if path.exists():
        info = path.stat()
        if not path.is_file() or info.st_uid != os.getuid() or info.st_mode & 0o777 != 0o600:
            raise ValueError("R2 설정 소유자와 권한을 확인하세요.")
        lines = path.read_text().splitlines()
        values = dict(line.split("=", 1) for line in lines)
        if len(lines) != 5 or len(values) != 5:
            raise ValueError("R2 설정 항목 오류")
        validate(values, channel)
    else:
        if not sys.stdin.isatty():
            raise ValueError("키는 VM 터미널에서 직접 입력하세요.")
        account = input("Cloudflare Account ID: ").strip()
        bucket = f"r6-{channel}-backups"
        print(f"{bucket} 전용 S3 키를 입력하세요.")
        values = {
            "R2_ENDPOINT": f"https://{account}.r2.cloudflarestorage.com",
            "R2_BACKUP_BUCKET": bucket,
            "R6_BACKUP_PREFIX": f"r6/{channel}-{secrets.token_hex(16)}",
            "AWS_ACCESS_KEY_ID": getpass.getpass("Access Key ID: ").strip(),
            "AWS_SECRET_ACCESS_KEY": getpass.getpass("Secret Access Key: ").strip(),
        }
        validate(values, channel)
        with tempfile.NamedTemporaryFile("w", dir=path.parent) as tmp:
            for key, value in values.items():
                tmp.write(f"{key}={value}\n")
            tmp.flush()
            os.link(tmp.name, path)
    print(f"R2 백업 위치 · {values['R2_BACKUP_BUCKET']}/{values['R6_BACKUP_PREFIX']}")


if __name__ == "__main__":
    configure(sys.argv[1])
