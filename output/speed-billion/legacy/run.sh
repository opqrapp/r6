#!/usr/bin/env bash
# In-memory outline models only. No storage, TextKit, native event loop or GPU.
set -euo pipefail
legacy=$(cd "$(dirname "$0")" && pwd)
here="$legacy/../../../script/performance/memory"
driver="$legacy/main.swift"
if [[ $# -gt 0 ]]; then
    [[ $# == 1 && -f $1 ]] || exit 2
    fixture="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
    driver="$legacy/pages/main.swift"
fi
cd "$here/../../.."
export BLOOD_CC="$(xcrun --find clang)"
export PATH="$(dirname "$BLOOD_CC"):$PATH:$HOME/.blood/bin"
mkdir -p .build/mem
out=$(mktemp -d "$PWD/.build/mem/stage.XXXXXXXX")
trap 'find "$out" -depth -delete' EXIT
build() {
    blood build outline --release --target macos-arm64 --emit staticlib \
        --emit-header outline.h -o liboutline.a >&2
}
git archive 69264ddd7b789a46368bc996fedd499e1eeb0915 packages/outline packages/outline-swift | tar xf - -C "$out"
(
    cd "$out/packages/outline"
    build
    printf '#include "outline.h"\n#include "metrics.h"\n' > bridge.h
    xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -I "$here" \
        -import-objc-header bridge.h ../outline-swift/Sources/*.swift "$driver" \
        liboutline.a -o "$out/swift"
)
if [[ $# == 1 ]]; then
    "$out/swift" "$fixture"
    exit
fi
source apps/desktop/BloodUI/sources.sh
desktop_sources "$PWD/apps/desktop/BloodUI"
check_blood_basenames "${sources[@]}" "$here/model.blood"
mkdir "$out/current"
cp "${sources[@]}" "$here/model.blood" "$out/current/"
cd "$out/current"
build
xcrun clang -O2 -I. "$here/main.c" liboutline.a -Wl,-dead_strip -o blood-probe
echo model,rows,row_bytes,index_bytes,page_bytes,step,ms,rss_bytes,peak_rss_bytes,footprint_bytes
for count in 10000 100000 1000000; do
    ../swift "$count"
    ./blood-probe "$count"
done
