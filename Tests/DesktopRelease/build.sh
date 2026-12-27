#!/usr/bin/env bash
set -euo pipefail
cd -P "$(dirname "$0")/../.."
mkdir -p .build
fixture=$(mktemp -d "$PWD/.build/desktop release.XXXXXXXX")
trap 'rm -rf "$fixture"' EXIT
mkdir -p "$fixture"/{script/desktop,apps,.build}
cp script/{build_core,swift_sources}.sh "$fixture/script/"
cp script/desktop/{build.sh,sparkle.sh,package.py,verify.py} "$fixture/script/desktop/"
cp -R apps/desktop "$fixture/apps/"
cp -R packages "$fixture/"
for file in .build/Sparkle-*.tar.xz; do
  if [[ -f "$file" ]]; then cp "$file" "$fixture/.build/"; fi
done
cd "$fixture"

# Build real bundles with a throwaway update key.
keys=$(xcrun swift -e 'import CryptoKit
let key = Curve25519.Signing.PrivateKey()
print(key.rawRepresentation.base64EncodedString(), key.publicKey.rawRepresentation.base64EncodedString())')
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
reject desktop-v1.2.3 0 "$key"
reject desktop-v1.2.3 1 invalid
[[ ! -e dist ]]

check_bundle() {
  local channel=$1 icon=$2 name=파도파도
  local tag=desktop-v1.2.3
  if [[ $channel == beta ]]; then tag+=-beta.1; fi
  rm -rf "dist/release/$name.app"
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
  # Exercise Sparkle on both ad-hoc bundles without requiring Apple credentials.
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
  ditto -x -k dist/release/assets/*.zip "$channel"
  codesign --verify --strict --deep "$channel/$name.app"
  local contents="$channel/$name.app/Contents"
  local info="$contents/Info.plist"
  [[ $(plutil -extract CFBundleName raw "$info") == "$name" ]]
  [[ $(plutil -extract CFBundleDisplayName raw "$info") == "$name" ]]
  test "$(plutil -extract CFBundleIconFile raw "$info")" = AppIcon.icns
  test "$(find "$contents/Resources" -name 'AppIcon*.icns')" = "$contents/Resources/AppIcon.icns"
  cmp "apps/desktop/Resources/Brand/$icon" "$contents/Resources/AppIcon.icns"
  [[ ! -e "$contents/Resources/Logo.png" ]]
  [[ $(plutil -extract CFBundleIdentifier raw "$info") == "com.opqrapp.r6.prod" ]]
  [[ $(plutil -extract R6ReleaseVersion raw "$info") == "${tag#desktop-v}" ]]
  [[ $(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes raw "$info") == 1 ]]
  [[ $(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw "$info") == r6 ]]
  [[ $(plutil -extract CFBundleShortVersionString raw "$info") == 1.2.3 ]]
  [[ $(plutil -extract CFBundleVersion raw "$info") == 42 ]]
  [[ $(plutil -extract SUFeedURL raw "$info") == "https://opqrapp.github.io/r6/prod/appcast.xml" ]]
  [[ $(plutil -extract SUPublicEDKey raw "$info") == "$key" ]]
  [[ $(plutil -extract SUSignedFeedFailureExpirationInterval raw "$info") == 0 ]]
  for setting in SUEnableAutomaticChecks SUVerifyUpdateBeforeExtraction SURequireSignedFeed SURequireFeedBundleIdentifier; do
    [[ $(plutil -extract "$setting" raw "$info") == true ]]
  done
  for setting in SUAutomaticallyUpdate SUAllowsPackageUpdates; do
    [[ $(plutil -extract "$setting" raw "$info") == false ]]
  done
  for type in 0 1; do
    [[ $(plutil -extract "CFBundleDocumentTypes.$type.LSHandlerRank" raw "$info") == Owner ]]
  done
  cmp .build/sparkle/LICENSE "$contents/Resources/Sparkle-LICENSE.txt"
  otool -L "$contents/MacOS/r6" | grep -F '@rpath/Sparkle.framework/' >/dev/null
}
check_bundle prod AppIcon.icns
cp dist/release/assets/appcast.xml dist/release/previous-prod.xml
check_bundle beta AppIconBeta.icns
[[ -s dist/release/assets/preview.xml && ! -e dist/release/assets/appcast.xml ]]
for file in .build/Sparkle-*.tar.xz; do echo broken > "$file"; done
if ./script/desktop/sparkle.sh >result 2>&1; then exit 1; fi
grep -q FAILED result
echo '데스크톱 배포 앱, 업데이트 채널 및 Sparkle 무결성 검사 통과'
