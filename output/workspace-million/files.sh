#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
result="$PWD/output/workspace-million/plain"
dest="$PWD/output/speed-million"
mkdir -p .build/million
stage=$(mktemp -d "$PWD/.build/million/files.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
git archive 69264ddd packages/outline packages/outline-swift | tar xf - -C "$stage"
source apps/desktop/BloodUI/sources.sh
desktop_sources "$PWD/apps/desktop/BloodUI"
mkdir "$stage/new"
cp "${sources[@]}" "$dest/files/measure_file.blood" "$stage/new/"
cd "$stage"
build() {
  blood build outline --release --target macos-arm64 --emit staticlib --emit-header outline.h -o liboutline.a
}
(cd packages/outline; build; xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -import-objc-header outline.h ../outline-swift/Sources/*.swift "$dest/files/main.swift" liboutline.a -o ../../old)
(cd new; build; xcrun clang -O2 -I. "$dest/files/main.c" liboutline.a -Wl,-dead_strip -o ../current)
python3 - <<'PY'
with open("short.r6","wb") as f:
    f.write(b'{"version":1,"rows":[')
    for i in range(1000000):
        if i: f.write(b',')
        f.write(b'{"id":%d,"parent":0,"text":"%010d"}'%(i+1,i))
    f.write(b']}')
PY
stat -f %z short.r6
for i in {1..6}; do
    order="old current"
    if ((i%2==0)); then order="current old"; fi
    for mode in $order; do
        /usr/bin/time -l "./$mode" > "$result/file-$mode-$i.txt" 2> "$result/file-$mode-$i.time"
    done
done
