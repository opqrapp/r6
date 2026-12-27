"""Build the app, then package the notarized app for Sparkle updates."""
import hashlib
import html
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from xml.etree import ElementTree

from verify import parse_tag

RELEASE = Path("dist/release")
ASSETS = RELEASE / "assets"
SPARKLE = Path(".build/sparkle/bin")
NAMESPACE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
DOWNLOAD = "https://github.com/opqrapp/r6/releases/download"
FEED = "appcast.xml"
PREVIEW = "preview.xml"
PREVIOUS_PROD = RELEASE / "previous-prod.xml"


def archive_name(tag):
    return f"r6-{tag.removeprefix('desktop-v')}-macos-arm64.zip"


def installer_name(tag):
    return Path(archive_name(tag)).with_suffix(".pkg").name


def checksums(archive, installer):
    lines = []
    for path in (archive, installer):
        if path.is_symlink() or not path.is_file() or not path.stat().st_size:
            raise SystemExit(f"릴리스 파일이 없거나 유효하지 않습니다. {path.name}")
        with path.open("rb") as stream:
            digest = hashlib.file_digest(stream, "sha256").hexdigest()
        lines.append(f"{digest}  {path.name}\n")
    return "".join(lines)


def release_notes(tag):
    body = ""
    if event := os.environ.get("GITHUB_EVENT_PATH"):
        body = json.loads(Path(event).read_bytes())["release"].get("body") or ""
    # GitHub release text is user input. Display it without executing HTML or loading remote images.
    text = html.escape(body.strip()).replace("\n", "<br>")
    return f"<strong>{html.escape(tag)}</strong><p>{text}</p>\n"


def build(tag, number):
    subprocess.run(["script/desktop/build.sh", tag, number,
                    os.environ["SPARKLE_PUBLIC_KEY"]], check=True)
    if ASSETS.exists():
        shutil.rmtree(ASSETS)
    ASSETS.mkdir()


def verify_archive(archive, app_name):
    with tempfile.TemporaryDirectory(dir=RELEASE) as directory:
        app = Path(directory) / app_name
        subprocess.run(["ditto", "-x", "-k", archive, directory], check=True)
        subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
        subprocess.run(["xcrun", "stapler", "validate", app], check=True)
        subprocess.run(["spctl", "--assess", "--type", "execute", "--verbose=4", app], check=True)


def check_feed(data, tag, size, *, legacy=False):
    channel, version, _ = parse_tag(tag)
    if legacy and channel != "beta":
        raise ValueError("이전 베타 앱에는 베타 릴리스만 사용할 수 있습니다.")
    feed, = ElementTree.fromstring(data).findall("channel")
    identifier, = feed.findall(NAMESPACE + "bundleIdentifier")
    expected_id = "com.opqrapp.r6.beta" if legacy else "com.opqrapp.r6.prod"
    if identifier.text != expected_id:
        raise ValueError("업데이트 피드의 앱 식별자가 채널과 다릅니다.")
    item, = feed.findall("item")
    expected_channels = ["beta"] if channel == "beta" and not legacy else []
    if [element.text for element in item.findall(NAMESPACE + "channel")] != expected_channels:
        raise ValueError("Sparkle 업데이트 채널이 릴리스 태그와 다릅니다.")
    enclosure, = item.findall("enclosure")
    signature = enclosure.get(NAMESPACE + "edSignature")
    number = item.findtext(NAMESPACE + "version", "")
    if (not signature or not number.isdecimal() or int(number) < 1
            or item.findtext(NAMESPACE + "shortVersionString") != version
            or enclosure.get("url") != f"{DOWNLOAD}/{tag}/{archive_name(tag)}"
            or enclosure.get("length") != str(size)):
        raise ValueError("업데이트의 버전, 다운로드 주소, 크기 또는 Sparkle 서명을 확인하세요.")
    return int(number), signature


def sign(tag, number):
    key = os.environ.pop("SPARKLE_PRIVATE_KEY", "").strip()
    if not key:
        raise ValueError("Sparkle 서명용 개인키가 없습니다.")

    def sparkle(tool, *args):
        subprocess.run([SPARKLE / tool, "--ed-key-file", "-", *args],
                       input=key + "\n", text=True, check=True)

    channel, _, _ = parse_tag(tag)
    app = RELEASE / "파도파도.app"
    if PREVIOUS_PROD.exists():
        sparkle("sign_update", "--verify", PREVIOUS_PROD)
    # generate_appcast scans every package in its input. Keep the installer out of the feed.
    with tempfile.TemporaryDirectory(dir=RELEASE) as directory:
        archive = Path(directory) / archive_name(tag)
        feed = Path(directory) / FEED
        subprocess.run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app, archive],
                       check=True)
        verify_archive(archive, app.name)
        archive.with_suffix(".html").write_text(release_notes(tag), encoding="utf-8")
        # generate_appcast may exit successfully with an unsigned enclosure for a mismatched key.
        options = ["--channel", "beta"] if channel == "beta" else []
        sparkle("generate_appcast", *options, "--download-url-prefix", f"{DOWNLOAD}/{tag}/",
                "--embed-release-notes", "--maximum-deltas", "0", directory)
        actual, signature = check_feed(feed.read_bytes(), tag, archive.stat().st_size)
        if actual != int(number):
            raise ValueError("앱 빌드 번호가 요청한 번호와 다릅니다.")
        sparkle("sign_update", "--verify", feed)
        sparkle("sign_update", "--verify", archive, signature)
        manifest = checksums(archive, ASSETS / installer_name(tag))
        archive.replace(ASSETS / archive.name)
        feed.replace(ASSETS / (PREVIEW if channel == "beta" else FEED))
    (ASSETS / "SHA256SUMS").write_text(manifest, encoding="ascii")


if __name__ == "__main__":
    if len(sys.argv) != 4 or sys.argv[1] not in ("build", "sign"):
        sys.exit("usage: package.py build|sign <desktop-tag> <build-number>")
    action, release_tag, build_number = sys.argv[1:]
    parse_tag(release_tag)
    if not build_number.isdecimal() or int(build_number) <= 0:
        sys.exit("빌드 번호에 양의 정수가 필요합니다.")
    (build if action == "build" else sign)(release_tag, build_number)
