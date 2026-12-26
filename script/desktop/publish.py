"""Publish verified release assets, then assemble both channels for a single Pages deployment."""
import hashlib
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

from package import ASSETS, DOWNLOAD, RELEASE, archive_name, check_feed, checksums, installer_name
from verify import api, check_release, parse_tag

REPO = "opqrapp/r6"
PAGES = RELEASE / "pages"
FEED = "appcast.xml"


def latest_releases(releases):
    # The feed is uploaded last, so drafts, server tags and incomplete builds cannot replace it.
    latest = {}
    for release in releases:
        tag = release["tag_name"]
        if release["draft"] or FEED not in asset_sizes(release):
            continue
        try:
            channel, version, beta = parse_tag(tag)
        except ValueError:
            continue
        check_release(release, tag, channel)
        order = (*map(int, version.split(".")), beta)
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


def prepare(tag, number, releases):
    channel, version, beta = parse_tag(tag)
    current = next(rel for rel in releases if rel["tag_name"] == tag)
    check_release(current, tag, channel)
    archive = ASSETS / archive_name(tag)
    installer = ASSETS / installer_name(tag)
    manifest = checksums(archive, installer)
    data = (ASSETS / FEED).read_bytes()
    build, _ = check_feed(data, tag, archive.stat().st_size)
    if build != number or (ASSETS / "SHA256SUMS").read_text(encoding="ascii") != manifest:
        raise SystemExit("릴리스의 빌드 번호 또는 ZIP, PKG 체크섬이 다릅니다.")

    feeds = {channel: data}
    for previous_channel, (order, release) in latest_releases(releases).items():
        previous = release["tag_name"]
        if previous == tag:
            continue
        size = asset_sizes(release)[archive_name(previous)]
        published = download(previous, FEED, 2 * 1024 * 1024)
        prior_build, _ = check_feed(published, previous, size)
        if channel == previous_channel:
            if order >= (*map(int, version.split(".")), beta) or prior_build >= number:
                raise SystemExit("채널별 버전과 빌드 번호는 이전 릴리스보다 커야 합니다.")
        else:
            feeds[previous_channel] = published

    existing = asset_sizes(current)
    for filename in (archive.name, installer.name, "SHA256SUMS", FEED):
        publish_file(tag, filename, existing)
    if PAGES.exists():
        shutil.rmtree(PAGES)
    for key, contents in feeds.items():
        directory = PAGES / key
        directory.mkdir(parents=True)
        (directory / FEED).write_bytes(contents)


if __name__ == "__main__":
    if os.environ["GITHUB_REPOSITORY"] != REPO or sys.argv[1] != os.environ["GITHUB_REF_NAME"]:
        sys.exit("릴리스 대상 저장소와 태그를 확인하세요.")
    pages = api(f"repos/{REPO}/releases?per_page=100", "--paginate", "--slurp")
    prepare(sys.argv[1], int(sys.argv[2]), [release for page in pages for release in page])

    digests = {p.parent.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in PAGES.glob("*/" + FEED)}
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print("digests=" + json.dumps(digests), file=output)
