#!/usr/bin/env bash
set -euo pipefail
cd -P "$(dirname "$0")"
case "${1:-}" in
    ""|--test) ;;
    *) echo "usage: $0 [--test]" >&2; exit 2 ;;
esac
[[ $# -le 1 ]] || exit 2

# Use the same Apple SDK and Clang for Blood's Objective-C dependencies.
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
export PATH="$(dirname "$(xcrun --find clang)"):$PATH:$HOME/.blood/bin"

# Blood needs a provenance receipt on a cold cache. Only a disposable
# workspace may resolve dependencies. The checked-in lock stays immutable.
mkdir -p .build
stage=$(mktemp -d "$PWD/.build/build.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
mkdir "$stage/kit" "$stage/gallery"
cp workspace.blood package.lock "$stage/"
cp kit/package.blood "$stage/kit/"
cp gallery/package.blood "$stage/gallery/"
(cd "$stage" && blood pkg fetch)
cmp package.lock "$stage/package.lock"
blood pkg fetch --frozen

if [[ ${1:-} == --test ]]; then
    xcrun clang -fobjc-arc -Wall -Werror -framework AppKit Tests/UI3Assets.m -o "$stage/assets"
    "$stage/assets"
    blood check --frozen
    blood lint --frozen
    blood test --frozen
    blood build gallery.main --frozen -o "$stage/gallery-check"
    exit
fi

app="dist/Desk UI.app"
blood build gallery.main --frozen -o "$stage/DeskUI"
mkdir -p "$app/Contents/MacOS"
cp gallery/Info.plist "$app/Contents/"
mv "$stage/DeskUI" "$app/Contents/MacOS/DeskUI"
(
    cd ../..
    source script/desktop_resources.sh
    copy_ui3_resources "packages/desktop-ui/$app/Contents/Resources"
)
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf '%s\n' "$PWD/$app"
