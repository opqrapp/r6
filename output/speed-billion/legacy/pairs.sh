#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../../.."
export BLOOD_CC="$(xcrun --find clang)"
export PATH="$(dirname "$BLOOD_CC"):$PATH:$HOME/.blood/bin"
out=$(mktemp -d "$PWD/.build/pages/legacy.XXXXXXXX")
trap 'find "$out" -depth -delete' EXIT
git archive 69264ddd7b789a46368bc996fedd499e1eeb0915 packages/outline packages/outline-swift | tar xf - -C "$out"
(
    cd "$out/packages/outline"
    blood build outline --release --target macos-arm64 --emit staticlib --emit-header outline.h -o liboutline.a
    printf '#include "outline.h"\n#include "metrics.h"\n' > bridge.h
    xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -I "$here/../../../script/performance/memory" \
        -import-objc-header bridge.h ../outline-swift/Sources/*.swift "$here/pages/main.swift" \
        liboutline.a -o "$out/swift"
)
mkdir -p "$here/../pairs"
for i in 1 2 3 4 5 6; do
    order="swift blood"
    if (( i % 2 == 0 )); then order="blood swift"; fi
    for size in small billion; do
        for model in $order; do
            exe="$out/swift"
            if [[ $model == blood ]]; then exe=.build/pages/probe; fi
            "$exe" ".build/rebench/$size.sqlite" > "$here/../pairs/$model-$size-$i.csv"
        done
    done
done
