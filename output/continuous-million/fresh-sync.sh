#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
dir="$PWD/.build/continuous-million"
if [[ ! -d "$dir/new.r6workspace" ]]; then
    "$dir/probe/speed" "$dir/new.r6workspace" seed
fi
sed 's|.build/workspace-million/sections.r6workspace|.build/continuous-million/new.r6workspace|' output/sync-million/run.sh > "$dir/bench.sh"
bash "$dir/bench.sh"
