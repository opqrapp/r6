#!/usr/bin/env bash
set -euo pipefail
cd -P "$(dirname "$0")/../.."
mkdir -p .build
fixture=$(mktemp -d "$PWD/.build/desktop release.XXXXXXXX")
trap 'rm -rf "$fixture"' EXIT
mkdir -p "$fixture"/{script/desktop,apps,docs,.build}
cp docs/ui-glossary.md "$fixture/docs/"
cp script/{build_core,desktop_resources}.sh "$fixture/script/"
cp script/desktop/{build.sh,sparkle.sh,package.py,verify.py} "$fixture/script/desktop/"
cp -R apps/desktop "$fixture/apps/"
cp -R packages "$fixture/"
for file in .build/Sparkle-*.tar.xz; do
  if [[ -f "$file" ]]; then cp "$file" "$fixture/.build/"; fi
done
export PATH="$PATH:$HOME/.blood/bin"
keys=$(blood run Tests/DesktopRelease/test_key.blood)
cd "$fixture"
read -r secret key <<< "$keys"
unset GITHUB_EVENT_PATH
build=./script/desktop/build.sh
reject() {
  local status=0
  "$build" "$@" 2>error || status=$?
  [[ $status == 2 && -s error ]]
}
reject dev 1 "$key"
reject desktop-v1.2.3-beta.0 1 "$key"
reject desktop-v1.2.3 1 "$key"
reject desktop-v1.2.3-beta.1 0 "$key"
reject desktop-v1.2.3-beta.1 1 invalid
[[ ! -e dist ]]

check_bundle() {
  local name=dotbeam tag=desktop-v1.2.3-beta.1
  SPARKLE_PUBLIC_KEY="$key" python3 script/desktop/package.py build "$tag" 42
  local staged="dist/release/$name.staged"
  [[ -d "$staged" && ! -e "dist/release/$name.app" ]]
  [[ $(plutil -extract R6StagedBuild raw "$staged/Contents/Info.plist") == true ]]
  # Test the startup guard before and after renaming the ad-hoc build to .app.
  python3 - "$staged" <<'PY'
import os
from pathlib import Path
import subprocess
import sys

staged = Path(sys.argv[1])
for bundle in (staged, staged.with_suffix(".app")):
    if bundle != staged:
        staged.rename(bundle)
    result = subprocess.run([bundle / "Contents/MacOS/r6"], timeout=5, capture_output=True, text=True,
                            env={"HOME": os.getcwd(), "CFFIXED_USER_HOME": os.getcwd()})
    if result.returncode != 1 or "배포 준비 중인 앱" not in result.stderr:
        raise SystemExit(f"임시 앱의 실행을 차단하지 못했습니다. {result}")
PY
  # Exercise Sparkle with a stand-in for the notarized installer.
  SPARKLE_PRIVATE_KEY="$secret" python3 - "$tag" <<'PY'
import sys
from unittest.mock import patch

sys.path.insert(0, "script/desktop")
import package

tag = sys.argv[1]
(package.ASSETS / package.installer_name(tag)).write_bytes(b"fixture")
with patch("package.verify_archive"):
    package.sign(tag, 42)
PY
  (cd dist/release/assets && shasum -a 256 -c SHA256SUMS)
  ditto -x -k dist/release/assets/*.zip unpacked
  codesign --verify --strict --deep "unpacked/$name.app"
  local contents="unpacked/$name.app/Contents"
  local info="$contents/Info.plist"
  [[ $(plutil -extract CFBundleName raw "$info") == "닷빔" ]]
  [[ $(plutil -extract CFBundleDisplayName raw "$info") == "$name" ]]
  local strings="$contents/Resources/en.lproj/InfoPlist.strings"
  [[ $(plutil -extract R6ProductName raw "$strings") == "$name" ]]
  [[ $(plutil -extract CFBundleDisplayName raw "$strings") == "$name" ]]
  if plutil -extract CFBundleName xml1 -o - "$strings" >/dev/null 2>&1; then return 1; fi
  test "$(plutil -extract CFBundleIconFile raw "$info")" = AppIcon.icns
  test "$(find "$contents/Resources" -name 'AppIcon*.icns')" = "$contents/Resources/AppIcon.icns"
  cmp "apps/desktop/Resources/Brand/AppIcon.icns" "$contents/Resources/AppIcon.icns"
  [[ ! -e "$contents/Resources/Logo.png" ]]
  [[ $(plutil -extract CFBundleIdentifier raw "$info") == "com.opqrapp.r6.prod" ]]
  [[ $(plutil -extract R6ReleaseVersion raw "$info") == 1.2.3 ]]
  [[ $(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes raw "$info") == 1 ]]
  [[ $(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw "$info") == r6 ]]
  [[ $(plutil -extract CFBundleShortVersionString raw "$info") == 1.2.3 ]]
  [[ $(plutil -extract CFBundleVersion raw "$info") == 42 ]]
  [[ $(plutil -extract SUFeedURL raw "$info") == "https://opqrapp.github.io/r6/prod/appcast.xml" ]]
  [[ $(plutil -extract SUPublicEDKey raw "$info") == "$key" ]]
  [[ $(plutil -extract R6UpdateCheckInterval raw "$info") == 60 ]]
  if plutil -extract R6TestBetaUpdates raw "$info" >/dev/null 2>&1; then return 1; fi
  [[ $(plutil -extract SUSignedFeedFailureExpirationInterval raw "$info") == 0 ]]
  for setting in SUEnableAutomaticChecks SUVerifyUpdateBeforeExtraction SURequireSignedFeed SURequireFeedBundleIdentifier; do
    [[ $(plutil -extract "$setting" raw "$info") == true ]]
  done
  for setting in SUAutomaticallyUpdate SUAllowsPackageUpdates; do
    [[ $(plutil -extract "$setting" raw "$info") == false ]]
  done
  for type in 0 1 2; do
    [[ $(plutil -extract "CFBundleDocumentTypes.$type.LSHandlerRank" raw "$info") == Owner ]]
  done
  cmp .build/sparkle/LICENSE "$contents/Resources/Sparkle-LICENSE.txt"
  otool -L "$contents/MacOS/r6" | grep -F '@rpath/Sparkle.framework/' >/dev/null
}
check_bundle
[[ -s dist/release/assets/preview.xml && ! -e dist/release/assets/appcast.xml ]]
mv dist/release/assets dist/release/beta
mv "dist/release/dotbeam.app" "unused.app"
beta=desktop-v1.2.3-beta.1
prod=desktop-v1.2.3
promote() {
  BETA_TAG="$beta" SPARKLE_PRIVATE_KEY="$secret" python3 script/desktop/package.py sign "$prod" 42
}
# Changing both the installer and its checksum still requires the original signature.
(
  cd dist/release/beta
  cp SHA256SUMS original
  echo changed > r6-1.2.3-beta.1-macos-arm64.pkg
  shasum -a 256 *.zip *.pkg > SHA256SUMS
)
if promote >result 2>&1; then exit 1; fi
[[ ! -e dist/release/assets ]]
mv dist/release/beta/original dist/release/beta/SHA256SUMS
printf fixture > dist/release/beta/r6-1.2.3-beta.1-macos-arm64.pkg
promote
(cd dist/release/assets && shasum -a 256 -c SHA256SUMS)
for extension in pkg zip; do
  cmp dist/release/beta/*."$extension" dist/release/assets/*."$extension"
done
[[ ! -e dist/release/assets/preview.xml ]]
python3 - "$beta" "$prod" <<'PY'
import sys
sys.path.insert(0, "script/desktop")
import package

beta, prod = sys.argv[1:]
size = (package.ASSETS / package.archive_name(prod)).stat().st_size
preview = package.check_feed((package.BETA_ASSETS / package.PREVIEW).read_bytes(), beta, size)
stable = package.check_feed((package.ASSETS / package.FEED).read_bytes(), prod, size)
if preview != stable or stable[0] != 42:
    sys.exit("승격 전후 빌드 번호 또는 ZIP 서명이 다릅니다.")
PY
for file in .build/Sparkle-*.tar.xz; do echo broken > "$file"; done
if ./script/desktop/sparkle.sh >result 2>&1; then exit 1; fi
grep -q FAILED result
echo '데스크톱 배포 앱, 업데이트 채널 및 Sparkle 무결성 검사 통과'
