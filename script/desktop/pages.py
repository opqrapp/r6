"""Verify the exact feeds served to Sparkle after the official Pages action succeeds."""
import hashlib
import json
import os
import re
import time
from urllib.request import urlopen

SITE = "https://opqrapp.github.io/r6"


def verify_live(digests):
    if set(digests) != {"prod", "preview", "beta"} or not all(
        re.fullmatch("[0-9a-f]{64}", value) for value in digests.values()
    ):
        raise SystemExit("세 피드의 SHA-256을 확인하세요.")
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
    verify_live(json.loads(os.environ["FEED_DIGESTS"]))
