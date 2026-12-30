#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dest="$PWD/output/workspace-million"
out="$PWD/.build/workspace-million"
bash "$dest/build.sh"
exe="$out/probe/speed"
file="$out/sections.r6workspace"
if [[ ! -d $file ]]; then "$exe" "$file" seed; fi
for i in {1..6}; do
    "$exe" "$file" >"$dest/section-$i.txt"
done
