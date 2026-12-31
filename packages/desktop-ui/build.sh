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
mkdir "$stage/canvas" "$stage/kit" "$stage/gallery"
cp workspace.blood package.lock "$stage/"
cp canvas/package.blood "$stage/canvas/"
cp kit/package.blood "$stage/kit/"
cp gallery/package.blood "$stage/gallery/"
(cd "$stage" && blood pkg fetch)
cmp package.lock "$stage/package.lock"
blood pkg fetch --frozen

if [[ ${1:-} == --test ]]; then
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
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf '%s\n' "$PWD/$app"
