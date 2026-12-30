"""Publish verified assets and keep the old Beta.app on its last compatible feed."""
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time

from package import (ASSETS, BETA_ASSETS, DOWNLOAD, FEED, PREVIEW, PREVIOUS_PROD, RELEASE,
                     SUMS, SUMS_SIGNATURE, archive_name, check_feed, checksums, installer_name)
from verify import api, build_version, check_release, parse_tag

REPO = "opqrapp/r6"
PAGES = RELEASE / "pages"


def release_order(version, beta):
    # A final release supersedes every beta with the same X.Y.Z.
    return (*map(int, version.split(".")), beta == 0, beta)


def latest_releases(releases):
    # The feed is uploaded last, so drafts, server tags and incomplete builds cannot replace it.
    latest = {}
    for release in releases:
        tag = release["tag_name"]
        assets = asset_sizes(release)
        if release["draft"] or not {FEED, PREVIEW}.intersection(assets):
            continue
        try:
            channel, version, beta = parse_tag(tag)
        except ValueError:
            continue
        check_release(release, tag, channel)
        if PREVIEW in assets:
            if channel != "beta" or FEED in assets:
                raise SystemExit("통합 앱의 베타 릴리스에만 preview.xml을 단독 첨부하세요.")
            channel = "preview"
        order = release_order(version, beta)
        if channel not in latest or latest[channel][0] < order:
            latest[channel] = order, release
    return latest


def asset_sizes(release):
    return {asset["name"]: asset["size"] for asset in release["assets"]
            if asset["state"] == "uploaded"}


def download(tag, name, limit):
    # Check the same unauthenticated link as the app, without passing GitHub credentials.
    return subprocess.check_output([
        "curl", "--fail", "--silent", "--show-error", "--location", "--proto", "=https",
        "--retry", "3", "--retry-all-errors", "--max-time", "120", "--max-filesize", str(limit),
        f"{DOWNLOAD}/{tag}/{name}",
    ], timeout=300)


def publish_file(tag, name, existing):
    path = ASSETS / name
    if name not in existing:
        subprocess.run(["gh", "release", "upload", tag, path, "--repo", REPO],
                       timeout=180, check=True)
    if download(tag, name, path.stat().st_size) != path.read_bytes():
        raise SystemExit(f"{name}의 공개 다운로드와 빌드 결과가 다릅니다. 원래 아티팩트로 다시 시도하세요.")


def published_feed(release):
    tag = release["tag_name"]
    assets = asset_sizes(release)
    name = PREVIEW if PREVIEW in assets else FEED
    data = download(tag, name, 2 * 1024 * 1024)
    legacy = release["prerelease"] and name == FEED
    build, _ = check_feed(data, tag, assets[archive_name(tag)], legacy=legacy)
    return data, build


def read_feeds(latest):
    # At most three channels. Keep validation and writes on the calling thread.
    with ThreadPoolExecutor(max_workers=3) as pool:
        return dict(zip(latest, pool.map(published_feed, [entry[1] for entry in latest.values()]), strict=True))


def previous_prod(releases):
    # Use the original release asset, even if the Pages site is unavailable.
    previous = latest_releases(releases).get("prod")
    PREVIOUS_PROD.unlink(missing_ok=True)
    if previous:
        data, _ = published_feed(previous[1])
        RELEASE.mkdir(parents=True, exist_ok=True)
        PREVIOUS_PROD.write_bytes(data)


def promotion_source(tag, beta_tag, latest):
    preview = latest.get("preview")
    if not preview or preview[1]["tag_name"] != beta_tag or tag != f"desktop-v{build_version(beta_tag)}":
        raise SystemExit("같은 버전의 최신 베타만 정식으로 승격할 수 있습니다.")
    return preview[1]


def fetch_beta(tag, beta_tag, releases):
    release = promotion_source(tag, beta_tag, latest_releases(releases))
    sizes = asset_sizes(release)
    files = {SUMS: 1024, SUMS_SIGNATURE: 128, PREVIEW: 2 * 1024 * 1024,
             archive_name(beta_tag): 512 * 1024 * 1024, installer_name(beta_tag): 512 * 1024 * 1024}
    if any(not 0 < sizes.get(name, 0) <= limit for name, limit in files.items()):
        raise SystemExit("베타 원본 파일 또는 서명이 없거나 크기가 유효하지 않습니다.")
    BETA_ASSETS.mkdir(parents=True)
    for name in files:
        data = download(beta_tag, name, sizes[name])
        if len(data) != sizes[name]:
            raise SystemExit(f"베타 원본 파일 크기가 다릅니다. {name}")
        (BETA_ASSETS / name).write_bytes(data)


def write_pages(feeds):
    if PAGES.exists():
        shutil.rmtree(PAGES)
    for key, contents in feeds.items():
        directory = PAGES / key
        directory.mkdir(parents=True)
        (directory / FEED).write_bytes(contents)


def recover(releases, expected):
    latest = latest_releases(releases)
    if not {"prod", "beta"}.issubset(latest):
        raise SystemExit("복구하려면 정식과 이전 베타 앱의 피드가 필요합니다.")
    if "preview" not in latest or latest["preview"][0] < latest["prod"][0]:
        latest["preview"] = latest["prod"]
    if set(latest) != set(expected):
        raise SystemExit("복구할 세 피드의 SHA-256을 확인하세요.")
    feeds = {}
    for channel, (data, _) in read_feeds(latest).items():
        _, release = latest[channel]
        if hashlib.sha256(data).hexdigest() != expected[channel]:
            raise SystemExit(f"{channel} 최신 피드가 승인한 SHA-256과 다릅니다.")
        feeds[channel] = data
        print(f"{channel} · {release['tag_name']} 피드 확인")
    write_pages(feeds)


def prepare(tag, number, releases, beta_tag=""):
    channel, version, beta = parse_tag(tag)
    current = next(rel for rel in releases if rel["tag_name"] == tag)
    check_release(current, tag, channel)
    archive = ASSETS / archive_name(tag)
    installer = ASSETS / installer_name(tag)
    manifest = checksums(archive, installer)
    feed_name = PREVIEW if beta else FEED
    data = (ASSETS / feed_name).read_bytes()
    build, signature = check_feed(data, tag, archive.stat().st_size)
    if build != number or (ASSETS / SUMS).read_text(encoding="ascii") != manifest:
        raise SystemExit("릴리스의 빌드 번호 또는 ZIP, PKG 체크섬이 다릅니다.")

    # Never change the legacy beta feed. Both opt-in and stable now install PadoPado.app.
    latest = latest_releases(releases)
    feeds = {"preview": data}
    if beta:
        if not (ASSETS / SUMS_SIGNATURE).read_bytes().strip():
            raise SystemExit("베타 체크섬 서명이 없습니다.")
    else:
        promotion_source(tag, beta_tag, latest)
        expected = checksums(archive, installer, source_tag=beta_tag).encode("ascii")
        if download(beta_tag, SUMS, 1024) != expected:
            raise SystemExit("정식 ZIP 또는 PKG가 베타와 다릅니다.")
        feeds["prod"] = data
    previous = {key: entry for key, entry in latest.items() if entry[1]["tag_name"] != tag}
    for previous_channel, (published, prior_build) in read_feeds(previous).items():
        order, _ = previous[previous_channel]
        if not beta and previous_channel == "preview":
            if check_feed(published, beta_tag, archive.stat().st_size) != (number, signature):
                raise SystemExit("승격할 베타의 빌드 번호 또는 ZIP 서명이 다릅니다.")
            continue
        if order >= release_order(version, beta) or prior_build >= number:
            raise SystemExit("버전과 빌드 번호는 이전 정식과 베타 릴리스보다 커야 합니다.")
        feeds.setdefault(previous_channel, published)

    if set(feeds) != {"prod", "preview", "beta"}:
        raise SystemExit("정식과 이전 베타 앱의 피드를 확인하세요.")
    existing = asset_sizes(current)
    filenames = [archive.name, installer.name, SUMS]
    if beta:
        filenames.append(SUMS_SIGNATURE)
    # Independent assets may finish in any order. The feed marks a complete release.
    with ThreadPoolExecutor(max_workers=4) as pool:
        uploads = [pool.submit(publish_file, tag, name, existing) for name in filenames]
        for upload in uploads:
            upload.result()
    started_ns = time.monotonic_ns()
    publish_file(tag, feed_name, existing)
    write_pages(feeds)
    return started_ns


if __name__ == "__main__":
    if os.environ["GITHUB_REPOSITORY"] != REPO:
        sys.exit("릴리스 대상 저장소를 확인하세요.")
    pages = api(f"repos/{REPO}/releases?per_page=100", "--paginate", "--slurp")
    releases = [release for page in pages for release in page]
    if sys.argv[1:] == ["--inputs"]:
        previous_prod(releases)
        tag = os.environ["GITHUB_REF_NAME"]
        if parse_tag(tag)[0] == "prod":
            fetch_beta(tag, os.environ["BETA_TAG"], releases)
        sys.exit(0)
    if os.environ["GITHUB_EVENT_NAME"] != "workflow_dispatch" or os.environ["GITHUB_REF"] != "refs/heads/main":
        sys.exit("게시와 복구는 main에서만 실행하세요.")
    if sys.argv[1:] == ["--recover"]:
        recover(releases, {"prod": os.environ["PROD_SHA256"], "beta": os.environ["BETA_SHA256"],
                           "preview": os.environ["PREVIEW_SHA256"]})
    elif sys.argv[1:] == ["--publish"]:
        tag = os.environ["SOURCE_TAG"]
        current = next((release for release in releases if release["tag_name"] == tag), None)
        if not current or current["id"] != int(os.environ["RELEASE_ID"]):
            sys.exit("발행한 릴리스가 교체되었습니다.")
        started = prepare(tag, int(os.environ["BUILD_NUMBER"]), releases, os.environ.get("BETA_TAG", ""))
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            print(f"started_ns={started}", file=output)
    else:
        sys.exit("게시 또는 복구 작업을 지정하세요.")

    digests = {p.parent.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in PAGES.glob("*/" + FEED)}
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print("digests=" + json.dumps(digests), file=output)
