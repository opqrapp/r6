#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dest="$PWD/output/workspace-million"
out="$PWD/.build/workspace-million"
store="$out/sections.r6workspace"
old="$out/legacy/.build/storage-speed"
for i in {1..6}; do
    order="old new"
    if ((i%2==0)); then order="new old"; fi
    for mode in $order; do
        if [[ "$mode" == old ]]; then
            "$old" "$store" >"$dest/old-section-$i.txt"
        else
            "$out/probe/speed" "$store" >"$dest/section-$i.txt"
        fi
    done
done
