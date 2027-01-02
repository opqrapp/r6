"""Validate CI feedback settings and transfer them inside the private deployment stage."""
from dataclasses import dataclass
import hashlib
import os
import re
import subprocess
import tempfile


@dataclass(frozen=True, repr=False)
class Feedback:
    environment: bytes
    pem: bytes


def read_feedback(channel):
    app = os.environ.pop("R6_FEEDBACK_GITHUB_APP_ID", "")
    installation = os.environ.pop("R6_FEEDBACK_GITHUB_INSTALLATION_ID", "")
    pem = os.environ.pop("R6_FEEDBACK_GITHUB_PRIVATE_KEY", "").replace("\r\n", "\n")
    review = os.environ.pop("R6_FEEDBACK_REVIEW_TOKEN", "")
    if channel not in ("beta", "prod"):
        raise SystemExit("피드백 서버 채널을 확인하세요.")
    for value in (app, installation):
        if not re.fullmatch("[1-9][0-9]{0,18}", value) or int(value) > 2**63 - 1:
            raise SystemExit("GitHub App ID와 설치 ID를 확인하세요.")
    if not re.fullmatch("[a-f0-9]{64}", review):
        raise SystemExit("R6_FEEDBACK_REVIEW_TOKEN을 확인하세요.")
    if not pem.endswith("\n"):
        pem += "\n"
    if len(pem) > 16384 or not pem.isascii() or not valid_rsa_key(pem.encode()):
        raise SystemExit("R6_FEEDBACK_GITHUB_PRIVATE_KEY에 RSA PEM 키를 등록하세요.")
    environment = (
        f"R6_FEEDBACK_GITHUB_APP_ID={app}\n"
        f"R6_FEEDBACK_GITHUB_INSTALLATION_ID={installation}\n"
        "R6_FEEDBACK_GITHUB_PRIVATE_KEY_FILE=/etc/r6-feedback-github.pem\n"
        f"R6_FEEDBACK_ORIGIN=https://r6-{channel}.exe.xyz\n"
        f"R6_FEEDBACK_REVIEW_TOKEN={review}\n"
    )
    return Feedback(environment.encode(), pem.encode())


def valid_rsa_key(pem):
    if not pem.startswith(b"-----BEGIN RSA PRIVATE KEY-----\n"):
        return False
    # Require exactly one unencrypted PKCS#1 key. OpenSSL 3+ defaults to PKCS#8.
    command = ["openssl", "rsa", "-passin", "pass:", "-check"]
    result = subprocess.run(command, input=pem, capture_output=True, timeout=10)
    if b"-----BEGIN PRIVATE KEY-----" in result.stdout:
        result = subprocess.run([*command, "-traditional"], input=pem, capture_output=True, timeout=10)
    return result.returncode == 0 and result.stdout == b"RSA key ok\n" + pem


def stage_feedback(vm, stage, feedback):
    # Only the public certificate leaves the VM. SDK uploads appear in command arguments.
    cert = vm.run("openssl req -new -x509 -key key -subj /CN=r6-feedback",
                  cwd=stage, check=True).stdout_bytes
    with tempfile.NamedTemporaryFile() as public:
        public.write(cert)
        public.flush()
        for name, contents in (("feedback.env", feedback.environment), ("feedback.pem", feedback.pem)):
            encrypted = subprocess.run(
                ["openssl", "cms", "-encrypt", "-binary", "-aes-256-cbc", "-outform", "DER", public.name],
                input=contents, capture_output=True, timeout=10, check=True,
            ).stdout
            vm.write_file(f"{stage}/{name}.sealed", encrypted, mode=0o600)
            result = vm.run(
                f"umask 077 && openssl cms -decrypt -binary -inform DER -inkey key "
                f"-in {name}.sealed -out {name} && sha256sum {name}",
                cwd=stage, check=True,
            )
            if result.stdout.split() != [hashlib.sha256(contents).hexdigest(), name]:
                raise SystemExit("VM에 전달된 피드백 설정의 내용이 다릅니다.")
