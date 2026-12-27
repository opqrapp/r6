#!/usr/bin/env bash
set -euo pipefail
cd -P "$(dirname "$0")/../.."

usage() {
  echo "usage: $0 <desktop-tag> <positive-build-number> <Sparkle-public-key>" >&2
  exit 2
}

[[ $# == 3 && $2 =~ ^[1-9][0-9]*$ ]] || usage
channel=$(python3 -c 'import sys; from script.desktop.verify import parse_tag; print(parse_tag(sys.argv[1])[0])' "$1") || usage
name=파도파도
release=${1#desktop-v}
version=${release%-beta.*}
build=$2
public_key=$3
[[ $public_key =~ ^[A-Za-z0-9+/]{43}=$ ]] || usage
[[ $(printf '%s' "$public_key" | base64 -D | base64) == "$public_key" ]] || usage

./script/desktop/sparkle.sh
./script/build_core.sh
source ./script/swift_sources.sh
build_swift_highlight
collect_swift_sources app

stage=$(mktemp -d .build/desktop.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/$name.app"
contents="$app/Contents"
mkdir -p "$contents"/{MacOS,Frameworks,Resources}
copy_desktop_resources "$contents/Resources" "$channel"
binary="$contents/MacOS/r6"
xcrun swiftc -O -whole-module-optimization -num-threads 8 -D R6_RELEASE \
  -swift-version 6 -target arm64-apple-macos15.0 -module-name R6 \
  -F .build/sparkle -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  "${highlight_flags[@]}" -import-objc-header .build/outline.h "${sources[@]}" .build/liboutline.a -o "$binary"
ditto .build/sparkle/Sparkle.framework "$contents/Frameworks/Sparkle.framework"
cp .build/sparkle/LICENSE "$contents/Resources/Sparkle-LICENSE.txt"

info="$contents/Info.plist"
cp apps/desktop/Info.plist "$info"
plutil -insert R6StagedBuild -bool true "$info"
plutil -replace CFBundleIdentifier -string "com.opqrapp.r6.prod" "$info"
# Replacing array element 0 with plutil can leave r6-dev as a second scheme.
plutil -replace CFBundleURLTypes.0.CFBundleURLSchemes -json '["r6"]' "$info"
plutil -replace CFBundleName -string "$name" "$info"
plutil -replace CFBundleDisplayName -string "$name" "$info"
plutil -replace CFBundleShortVersionString -string "$version" "$info"
plutil -replace CFBundleVersion -string "$build" "$info"
plutil -insert R6ReleaseVersion -string "$release" "$info"

plutil -insert SUFeedURL -string "https://opqrapp.github.io/r6/prod/appcast.xml" "$info"
plutil -insert SUPublicEDKey -string "$public_key" "$info"
plutil -insert SUEnableAutomaticChecks -bool true "$info"
plutil -insert SUAutomaticallyUpdate -bool false "$info"
plutil -insert SUVerifyUpdateBeforeExtraction -bool true "$info"
plutil -insert SURequireSignedFeed -bool true "$info"
plutil -insert SURequireFeedBundleIdentifier -bool true "$info"
# A bad feed must stay blocked even after Sparkle's default 20-day grace period.
plutil -insert SUSignedFeedFailureExpirationInterval -integer 0 "$info"
plutil -insert SUAllowsPackageUpdates -bool false "$info"

codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
# A linked framework alone does not mean the release-only updater was compiled.
nm -u "$binary" | grep -F 'SPUStandardUpdaterController' >/dev/null
otool -l "$binary" | grep -F '@executable_path/../Frameworks' >/dev/null
[[ -x "$contents/Frameworks/Sparkle.framework/Autoupdate" && ! -e "$contents/Helpers" ]]
[[ $(plutil -extract CFBundleIdentifier raw "$info") == "com.opqrapp.r6.prod" ]]
[[ $(plutil -extract SUFeedURL raw "$info") == "https://opqrapp.github.io/r6/prod/appcast.xml" ]]

mkdir -p dist/release
# Keep intermediate builds out of Finder's list of apps and document handlers.
rm -rf "dist/release/$name.staged"
mv "$app" "dist/release/$name.staged"
