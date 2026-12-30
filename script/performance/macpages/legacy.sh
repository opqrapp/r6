#!/usr/bin/env bash
# Compile the unchanged 69264ddd Outline, with a read-only adapter for .r6pages.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../../.."
export BLOOD_CC="$(xcrun --find clang)"
export PATH="$(dirname "$BLOOD_CC"):$PATH:$HOME/.blood/bin"
out="$PWD/.build/macpages"
mkdir -p "$out"
stage=$(mktemp -d "$out/legacy.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
git archive 69264ddd7b789a46368bc996fedd499e1eeb0915 packages/outline packages/outline-swift | tar xf - -C "$stage"
driver="$PWD/output/macpages/legacy/main.swift"
cd "$stage/packages/outline"
blood build outline --release --target macos-arm64 --emit staticlib --emit-header outline.h -o liboutline.a
printf '#include "outline.h"\n#include "measure.h"\n' > bridge.h
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -I "$here" -I "$here/../memory" \
    -import-objc-header bridge.h ../outline-swift/Sources/*.swift "$driver" liboutline.a -o "$out/swift"
