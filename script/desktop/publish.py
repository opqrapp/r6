"""Publish verified assets and keep the old Beta.app on its last compatible feed."""
import hashlib
import json
import os
import shutil
import subprocess
import sys

from package import (ASSETS, DOWNLOAD, FEED, PREVIEW, PREVIOUS_PROD, RELEASE, archive_name,
                     check_feed, checksums, installer_name)
from verify import api, check_release, parse_tag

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


def previous_prod(releases):
    # Use the original release asset, even if the Pages site is unavailable.
    previous = latest_releases(releases).get("prod")
    PREVIOUS_PROD.unlink(missing_ok=True)
    if previous:
        data, _ = published_feed(previous[1])
        PREVIOUS_PROD.write_bytes(data)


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
    for channel, (_, release) in latest.items():
        data, _ = published_feed(release)
        if hashlib.sha256(data).hexdigest() != expected[channel]:
            raise SystemExit(f"{channel} 최신 피드가 승인한 SHA-256과 다릅니다.")
        feeds[channel] = data
        print(f"{channel} · {release['tag_name']} 피드 확인")
    write_pages(feeds)


def prepare(tag, number, releases):
    channel, version, beta = parse_tag(tag)
    current = next(rel for rel in releases if rel["tag_name"] == tag)
    check_release(current, tag, channel)
    archive = ASSETS / archive_name(tag)
    installer = ASSETS / installer_name(tag)
    manifest = checksums(archive, installer)
    feed_name = PREVIEW if beta else FEED
    data = (ASSETS / feed_name).read_bytes()
    build, _ = check_feed(data, tag, archive.stat().st_size)
    if build != number or (ASSETS / "SHA256SUMS").read_text(encoding="ascii") != manifest:
        raise SystemExit("릴리스의 빌드 번호 또는 ZIP, PKG 체크섬이 다릅니다.")

    # Never change the legacy beta feed. Both opt-in and stable now install 파도파도.app.
    feeds = {"preview": data}
    if not beta:
        feeds["prod"] = data
    for previous_channel, (order, release) in latest_releases(releases).items():
        if release["tag_name"] == tag:
            continue
        published, prior_build = published_feed(release)
        if order >= release_order(version, beta) or prior_build >= number:
            raise SystemExit("버전과 빌드 번호는 이전 정식과 베타 릴리스보다 커야 합니다.")
        feeds.setdefault(previous_channel, published)

    if set(feeds) != {"prod", "preview", "beta"}:
        raise SystemExit("정식과 이전 베타 앱의 피드를 확인하세요.")
    existing = asset_sizes(current)
    for filename in (archive.name, installer.name, "SHA256SUMS", feed_name):
        publish_file(tag, filename, existing)
    write_pages(feeds)


if __name__ == "__main__":
    if os.environ["GITHUB_REPOSITORY"] != REPO:
        sys.exit("릴리스 대상 저장소를 확인하세요.")
    pages = api(f"repos/{REPO}/releases?per_page=100", "--paginate", "--slurp")
    releases = [release for page in pages for release in page]
    if sys.argv[1:] == ["--previous-prod"]:
        previous_prod(releases)
        sys.exit(0)
    if sys.argv[1:] == ["--recover"]:
        if os.environ["GITHUB_EVENT_NAME"] != "workflow_dispatch" or os.environ["GITHUB_REF"] != "refs/heads/main":
            sys.exit("피드 복구는 main에서 수동으로 실행하세요.")
        recover(releases, {"prod": os.environ["PROD_SHA256"], "beta": os.environ["BETA_SHA256"],
                           "preview": os.environ["PREVIEW_SHA256"]})
    else:
        if os.environ["GITHUB_EVENT_NAME"] != "release" or sys.argv[1] != os.environ["GITHUB_REF_NAME"]:
            sys.exit("릴리스 태그를 확인하세요.")
        prepare(sys.argv[1], int(sys.argv[2]), releases)

    digests = {p.parent.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in PAGES.glob("*/" + FEED)}
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print("digests=" + json.dumps(digests), file=output)
