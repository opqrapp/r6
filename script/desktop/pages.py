"""Deploy one immutable Pages artifact and verify the feeds served to Sparkle."""
import hashlib
import json
import os
import re
import subprocess
import time
from urllib.request import Request, urlopen

SITE = "https://opqrapp.github.io/r6"
ENDPOINT = "repos/opqrapp/r6/pages/deployments"


def build_version(run, attempt, artifact):
    # Beta and prod intentionally share a commit. Pages deduplicates by build version.
    return hashlib.sha256(f"r6/{run}/{attempt}/{artifact}".encode()).hexdigest()[:40]


def deploy(artifact, version):
    request = Request(os.environ["ACTIONS_ID_TOKEN_REQUEST_URL"], headers={
        "Authorization": "Bearer " + os.environ["ACTIONS_ID_TOKEN_REQUEST_TOKEN"],
    })
    with urlopen(request, timeout=30) as response:
        token = json.load(response)["value"]
    payload = {"artifact_id": artifact, "pages_build_version": version, "oidc_token": token}
    # Never put the OIDC token in arguments or print the request body.
    result = subprocess.check_output(["gh", "api", ENDPOINT, "--method", "POST", "--input", "-"],
                                     input=json.dumps(payload).encode(), timeout=60)
    deployment = json.loads(result)["id"]
    if not re.fullmatch(r"[a-zA-Z0-9_-]+", str(deployment)):
        raise SystemExit("Pages 게시 ID가 잘못되었습니다.")
    print(f"Pages 게시 ID · {deployment}", flush=True)
    deadline = time.monotonic() + 600
    while time.monotonic() < deadline:
        time.sleep(5)
        try:
            status = subprocess.check_output(["gh", "api", f"{ENDPOINT}/{deployment}", "--jq", ".status"],
                                             text=True, timeout=30).strip()
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
            continue
        if status == "succeed":
            return
        if status in {"deployment_failed", "deployment_content_failed", "deployment_cancelled", "deployment_lost"}:
            raise SystemExit(f"Pages 게시 실패 · {status}")
    raise SystemExit("Pages 게시 확인 시간 초과")


def verify_live(digests):
    # Allow stale 200s and cached 404s during Pages propagation. Never submit another deployment.
    deadline = time.monotonic() + 720
    while True:
        missing = []
        for channel, digest in digests.items():
            url = f"{SITE}/{channel}/appcast.xml"
            try:
                with urlopen(url, timeout=10) as response:
                    data = response.read(2 * 1024 * 1024 + 1)
                if hashlib.sha256(data).hexdigest() == digest:
                    continue
            except OSError as error:
                print(f"{channel} · {error}", flush=True)
            missing.append(channel)
        if not missing:
            print("공개 업데이트 피드와 서명 원본 일치")
            return
        if time.monotonic() >= deadline:
            raise SystemExit(f"공개 피드 확인 실패 · {', '.join(missing)}")
        time.sleep(20)


if __name__ == "__main__":
    digests = json.loads(os.environ["FEED_DIGESTS"])
    if not digests or not set(digests) <= {"beta", "prod"} or not all(
        re.fullmatch("[0-9a-f]{64}", digest) for digest in digests.values()
    ):
        raise SystemExit("게시할 피드의 SHA-256을 확인하세요.")
    artifact = int(os.environ["PAGES_ARTIFACT"])
    version = build_version(os.environ["GITHUB_RUN_ID"], os.environ["GITHUB_RUN_ATTEMPT"], artifact)
    deploy(artifact, version)
    verify_live(digests)
