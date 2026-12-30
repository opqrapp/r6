#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dest="$PWD/output/workspace-million"
out="$PWD/.build/workspace-million"
old="$out/legacy"
mkdir -p "$old/speed"
git archive 69264ddd | tar xf - -C "$old"
cp "$dest"/legacy/* "$old/speed/"
bash "$old/speed/build.sh"
for i in {1..6}; do
    "$old/.build/storage-speed" "$out/sections.r6workspace" > "$dest/old-section-$i.txt"
done
