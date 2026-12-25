"""Build a desktop archive, then sign it in a separate step with Sparkle."""
import hashlib
import html
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path
from xml.etree import ElementTree

from verify import parse_tag

RELEASE = Path("dist/release")
ASSETS = RELEASE / "assets"
SPARKLE = Path(".build/sparkle/bin")
NAMESPACE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
DOWNLOAD = "https://github.com/opqrapp/r6/releases/download"


def archive_name(tag):
    return f"r6-{tag.removeprefix('desktop-v')}-macos-arm64.zip"


def release_notes(tag):
    body = ""
    if event := os.environ.get("GITHUB_EVENT_PATH"):
        body = json.loads(Path(event).read_bytes())["release"].get("body") or ""
    # GitHub release text is user input. Display it without executing HTML or loading remote images.
    text = html.escape(body.strip()).replace("\n", "<br>")
    return f"<strong>{html.escape(tag)}</strong><p>{text}</p>\n"


def build(tag, number):
    channel, version, _ = parse_tag(tag)
    subprocess.run(["script/desktop/build.sh", channel, version, number,
                    os.environ["SPARKLE_PUBLIC_KEY"]], check=True)
    app = RELEASE / ("r6 Beta.app" if channel == "beta" else "r6.app")
    if ASSETS.exists():
        shutil.rmtree(ASSETS)
    ASSETS.mkdir()
    archive = ASSETS / archive_name(tag)
    subprocess.run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app, archive],
                   check=True)
    archive.with_suffix(".html").write_text(release_notes(tag), encoding="utf-8")


def check_feed(data, tag, size):
    channel, version, _ = parse_tag(tag)
    feed = ElementTree.fromstring(data).find("channel")
    if feed is None or feed.findtext(NAMESPACE + "bundleIdentifier") != f"com.opqrapp.r6.{channel}":
        raise ValueError("업데이트 피드의 앱 식별자가 채널과 다릅니다.")
    item, = feed.findall("item")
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

    archive = ASSETS / archive_name(tag)
    feed = ASSETS / "appcast.xml"
    # generate_appcast can exit successfully with an unsigned enclosure for a mismatched key.
    sparkle("generate_appcast", "--download-url-prefix", f"{DOWNLOAD}/{tag}/",
            "--embed-release-notes", "--maximum-deltas", "0", ASSETS)
    actual, signature = check_feed(feed.read_bytes(), tag, archive.stat().st_size)
    if actual != int(number):
        raise ValueError("앱 빌드 번호가 요청한 번호와 다릅니다.")
    sparkle("sign_update", "--verify", feed)
    sparkle("sign_update", "--verify", archive, signature)
    archive.with_suffix(".html").unlink()
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    (ASSETS / "SHA256SUMS").write_text(f"{digest}  {archive.name}\n", encoding="ascii")


if __name__ == "__main__":
    if len(sys.argv) != 4 or sys.argv[1] not in ("build", "sign"):
        sys.exit("usage: package.py build|sign <desktop-tag> <build-number>")
    action, release_tag, build_number = sys.argv[1:]
    parse_tag(release_tag)
    if not build_number.isdecimal() or int(build_number) <= 0:
        sys.exit("빌드 번호에 양의 정수가 필요합니다.")
    (build if action == "build" else sign)(release_tag, build_number)
