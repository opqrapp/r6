#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "${R6_BENCH_ROOT:-$here/../..}"
fonts="$(cd "$here/../../apps/desktop/Vendor/NanumSquareNeo" && pwd)"
ui="$PWD/apps/desktop/BloodUI"
source "$ui/sources.sh"
desktop_sources "$ui"
export PATH="$PATH:$HOME/.blood/bin"
export BLOOD_CC="$(xcrun --find clang)"
mkdir -p .build
stage=$(mktemp -d "$PWD/.build/pane-perf.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
if declare -F stage_desktop_workspace >/dev/null; then
    stage_desktop_workspace "$ui" "$stage" "$here/pane_benchmark.blood"
    cd "$stage/outline"
else
    # R6_BENCH_ROOT may select a revision from before the canvas dependency.
    check_blood_basenames "${sources[@]}" "$here/pane_benchmark.blood"
    cp "${sources[@]}" "$here/pane_benchmark.blood" "$stage/"
    stage_command_codes "$ui" "$stage"
    cd "$stage"
fi
blood build outline --release --target macos-arm64 --emit staticlib --emit-header outline.h -o liboutline.a >&2
xcrun clang -O2 -fobjc-arc -I. -Wl,-dead_strip "$here/panes.m" "$ui/Native/Measure.m" \
    liboutline.a -framework AppKit -framework CoreText -o measure
./measure "${1:-10000}" "${2:-5}" "${3:-1}" "$fonts"
