"""Run the Apple signing step with an isolated, short-lived macOS keychain."""
import base64
from contextlib import contextmanager
import os
from pathlib import Path
import re
import secrets
import shlex
import subprocess
import sys
import tempfile

from verify import build_version


def security(*args):
    return subprocess.check_output(["/usr/bin/security", *args], text=True)


def protected_command(command, *args):
    # security -i reads the password from stdin. Never log the command or echo its output.
    tokens = [command, *map(str, args)]
    if any(any(c in token for c in '\n\r"\\') for token in tokens):
        raise ValueError("키체인 명령에 사용할 수 없는 문자가 있습니다.")
    line = " ".join(f'"{token}"' for token in tokens)
    result = subprocess.run(["/usr/bin/security", "-i"], input=line + "\n", text=True,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if result.returncode:
        raise SystemExit(f"임시 키체인 설정 실패 ({command})")


def identity(identities, kind, team):
    names = re.findall(r'"([^"]+)"', identities)
    matching = [name for name in names if name.startswith(f"Developer ID {kind}: ")
                and name.endswith(f" ({team})")]
    if len(matching) != 1:
        raise SystemExit(f"Developer ID {kind} 인증서와 소속 팀을 확인하세요.")
    return matching[0]


@contextmanager
def signing_environment():
    team = os.environ["APPLE_TEAM_ID"]
    if not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise SystemExit("Apple 팀 ID를 확인하세요.")
    password = os.environ.pop("APPLE_CERTIFICATE_PASSWORD")
    if not password:
        raise SystemExit("P12 암호가 필요합니다.")
    app = base64.b64decode(os.environ.pop("APPLE_APPLICATION_P12_BASE64"), validate=True)
    installer = base64.b64decode(os.environ.pop("APPLE_INSTALLER_P12_BASE64"), validate=True)
    api_key = base64.b64decode(os.environ.pop("APPLE_API_KEY_P8_BASE64"), validate=True)
    if not app or not installer or not api_key.startswith(b"-----BEGIN PRIVATE KEY-----"):
        raise SystemExit("Apple 서명 및 공증 키를 확인하세요.")

    with tempfile.TemporaryDirectory(dir=os.environ.get("RUNNER_TEMP")) as folder:
        path = Path(folder).resolve()
        chain = path / "release.keychain-db"
        temp_password = secrets.token_hex(32)
        previous = shlex.split(security("list-keychains", "-d", "user"))
        try:
            protected_command("create-keychain", "-p", temp_password, chain)
            security("set-keychain-settings", "-lut", "5400", chain)
            protected_command("unlock-keychain", "-p", temp_password, chain)
            for name, data in (("Application", app), ("Installer", installer)):
                file = path / f"{name}.p12"
                file.write_bytes(data)
                protected_command("import", file, "-k", chain, "-f", "pkcs12", "-P", password,
                                  "-T", "/usr/bin/codesign", "-T", "/usr/bin/pkgbuild")
                file.unlink()
            protected_command("set-key-partition-list", "-S", "apple-tool:,apple:,codesign:",
                              "-s", "-k", temp_password, chain)
            security("list-keychains", "-d", "user", "-s", chain, *previous)
            identities = security("find-identity", "-v", "-p", "basic", chain)
            key_file = path / "AuthKey.p8"
            key_file.write_bytes(api_key)
            yield dict(os.environ, APPLE_APPLICATION_IDENTITY=identity(identities, "Application", team),
                       APPLE_INSTALLER_IDENTITY=identity(identities, "Installer", team),
                       APPLE_API_KEY_FILE=str(key_file), APPLE_KEYCHAIN=str(chain))
        finally:
            if chain.exists():
                # Deleting only our keychain also removes it from the search list.
                security("delete-keychain", chain)


if __name__ == "__main__":
    tag, build = sys.argv[1:]
    build_version(tag)
    with signing_environment() as env:
        subprocess.run(["script/desktop/sign_apple.sh", tag, build], env=env, check=True)
