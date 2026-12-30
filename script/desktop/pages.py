"""Verify the exact feeds served to Sparkle after the official Pages action succeeds."""
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
import re
import time
from urllib.request import urlopen

SITE = "https://opqrapp.github.io/r6"


def matches(channel, digest):
    url = f"{SITE}/{channel}/appcast.xml"
    try:
        with urlopen(url, timeout=10) as response:
            data = response.read(2 * 1024 * 1024 + 1)
        return hashlib.sha256(data).hexdigest() == digest
    except OSError as error:
        print(f"{channel} · {error}", flush=True)
        return False


def verify_live(digests):
    if set(digests) != {"prod", "preview", "beta"} or not all(
        re.fullmatch("[0-9a-f]{64}", value) for value in digests.values()
    ):
        raise SystemExit("세 피드의 SHA-256을 확인하세요.")
    # Allow stale 200s and cached 404s during Pages propagation. Never submit another deployment.
    deadline = time.monotonic() + 720
    interval = 1
    while True:
        with ThreadPoolExecutor(max_workers=3) as pool:
            results = pool.map(matches, digests, digests.values())
            missing = [key for key, ok in zip(digests, results, strict=True) if not ok]
        if not missing:
            print("공개 업데이트 피드와 서명 원본 일치")
            return
        if time.monotonic() >= deadline:
            raise SystemExit(f"공개 피드 확인 실패 · {', '.join(missing)}")
        time.sleep(interval)
        interval = min(interval * 2, 20)


def report_duration(started_ns):
    elapsed = time.monotonic_ns() - started_ns
    if elapsed < 0:
        raise SystemExit("피드 게시 시작 시각을 확인하세요.")
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
        print(f"릴리스 XML 게시부터 세 공개 주소 검증까지 {elapsed / 1e9:.3f}초 (목표 10초)", file=summary)
    if elapsed > 10_000_000_000:
        print("::warning::피드 게시 10초 목표 초과")


if __name__ == "__main__":
    verify_live(json.loads(os.environ["FEED_DIGESTS"]))
    if started := os.environ.get("FEED_STARTED_NS"):
        report_duration(int(started))
