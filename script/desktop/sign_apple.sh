#!/usr/bin/env bash
# The caller unlocks the temporary signing keychain. Stage only a verified installer.
set -euo pipefail
cd -P "$(dirname "$0")/../.."

fail() {
  echo "Apple 배포 서명 실패: $*" >&2
  exit 1
}

[[ $# == 2 && $2 =~ ^[1-9][0-9]*$ ]] || fail "desktop 베타 태그와 양수 빌드 번호가 필요합니다."
tag=$1
build=$2
version=$(python3 -c 'import sys; from script.desktop.verify import build_version; print(build_version(sys.argv[1]))' "$tag")
name=파도파도
release=${tag#desktop-v}
identifier="com.opqrapp.r6.prod"
staged="dist/release/$name.staged"
info="$staged/Contents/Info.plist"
installer="r6-$release-macos-arm64.pkg"
assets="dist/release/assets"

[[ -d $assets && ! -e $assets/$installer ]] || fail "설치 패키지의 출력 경로를 확인하세요."
[[ $(plutil -extract R6StagedBuild raw "$info") == true &&
   $(plutil -extract CFBundleName raw "$info") == "$name" &&
   $(plutil -extract CFBundleDisplayName raw "$info") == "$name" &&
   $(plutil -extract CFBundleIdentifier raw "$info") == "$identifier" &&
   $(plutil -extract R6ReleaseVersion raw "$info") == "$version" &&
   $(plutil -extract CFBundleShortVersionString raw "$info") == "$version" &&
   $(plutil -extract CFBundleVersion raw "$info") == "$build" ]] || fail "앱과 릴리스 정보가 다릅니다."
[[ $APPLE_TEAM_ID =~ ^[A-Z0-9]{10}$ &&
   $APPLE_APPLICATION_IDENTITY == "Developer ID Application: "*" ($APPLE_TEAM_ID)" &&
   $APPLE_INSTALLER_IDENTITY == "Developer ID Installer: "*" ($APPLE_TEAM_ID)" ]] ||
  fail "Developer ID 인증서의 종류와 팀을 확인하세요."
[[ -s $APPLE_API_KEY_FILE && -n $APPLE_API_KEY_ID && -n $APPLE_API_ISSUER_ID ]] ||
  fail "App Store Connect 팀 키를 확인하세요."

stage=$(mktemp -d dist/release/notary.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
auth=(--key "$APPLE_API_KEY_FILE" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID")

notarize() {
  local archive=$1 target=$2 id
  # Print the submission ID before waiting so even a timed-out run can be diagnosed.
  xcrun notarytool submit "$archive" "${auth[@]}" --output-format plist > "$stage/submission.plist"
  id=$(plutil -extract id raw "$stage/submission.plist")
  echo "공증 요청 $target ($id)"
  if ! xcrun notarytool wait "$id" "${auth[@]}" --timeout 20m --output-format plist > "$stage/result.plist"; then
    xcrun notarytool info "$id" "${auth[@]}" >&2 || true
    fail "$target 공증 대기 실패. 재제출 전 Apple에서 처리 상태를 확인하세요 ($id)."
  fi
  if [[ $(plutil -extract status raw "$stage/result.plist") != Accepted ]]; then
    xcrun notarytool log "$id" "${auth[@]}" >&2 || true
    fail "$target 공증 미승인 ($id)"
  fi
  xcrun stapler staple "$target"
  xcrun stapler validate "$target"
}

# Sparkle's helpers have distinct entitlements. Sign from the inside out.
app="$stage/$name.app"
ditto "$staged" "$app"
framework="$app/Contents/Frameworks/Sparkle.framework"
helpers="$framework/Versions/B"
sign=(codesign --force --sign "$APPLE_APPLICATION_IDENTITY" --timestamp --options runtime --keychain "$APPLE_KEYCHAIN")
"${sign[@]}" "$helpers/XPCServices/Installer.xpc"
"${sign[@]}" --preserve-metadata=entitlements "$helpers/XPCServices/Downloader.xpc"
"${sign[@]}" "$helpers/Autoupdate"
"${sign[@]}" "$helpers/Updater.app"
"${sign[@]}" "$framework"
plutil -remove R6StagedBuild "$app/Contents/Info.plist"
"${sign[@]}" "$app"
codesign --verify --deep --strict "$app"
codesign --display --verbose=4 "$app" 2>&1 | grep -Fx "TeamIdentifier=$APPLE_TEAM_ID" >/dev/null ||
  fail "앱의 서명 팀이 다릅니다."
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/app.zip"
notarize "$stage/app.zip" "$app"
spctl --assess --type execute --verbose=4 "$app"

# Install only 파도파도.app. Preserve any existing r6 Beta.app. Never follow another copy outside /Applications.
mkdir "$stage/payload"
# pkgbuild looks up Korean parent directories in decomposed form when writing its BOM.
payload_app=$(printf '%s.app' "$name" | iconv -f UTF-8 -t UTF-8-MAC)
ditto "$app" "$stage/payload/$payload_app"
cat > "$stage/components.plist" <<PLIST
<plist version="1.0"><array><dict>
  <key>RootRelativeBundlePath</key><string>$payload_app</string>
  <key>BundleIsRelocatable</key><false/>
  <key>BundleIsVersionChecked</key><true/>
  <key>BundleHasStrictIdentifier</key><true/>
  <key>BundleOverwriteAction</key><string>upgrade</string>
</dict></array></plist>
PLIST
pkg="$stage/$installer"
pkgbuild --root "$stage/payload" --component-plist "$stage/components.plist" \
  --identifier "$identifier.installer" --version "$version.$build" --install-location /Applications \
  --keychain "$APPLE_KEYCHAIN" --sign "$APPLE_INSTALLER_IDENTITY" --timestamp "$pkg"
pkgutil --check-signature "$pkg" | grep -F "$APPLE_INSTALLER_IDENTITY" >/dev/null ||
  fail "설치 패키지의 서명 인증서가 다릅니다."
notarize "$pkg" "$pkg"
spctl --assess --type install --verbose=4 "$pkg"
rm -rf "dist/release/$name.app"
mv "$app" dist/release/
mv "$pkg" "$assets/"
