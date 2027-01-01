#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$2
cd "$1"
ui="$PWD/apps/desktop/BloodUI"
source "$ui/sources.sh"
desktop_sources "$ui"
export PATH="$PATH:$HOME/.blood/bin"
export BLOOD_CC="$(xcrun --find clang)"
stage=$(mktemp -d "$(dirname "$out")/stage.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
stage_desktop_workspace "$ui" "$stage" "$here/probe.blood"
cd "$stage/outline"
blood build outline --release --target macos-arm64 --emit staticlib --emit-header outline.h -o liboutline.a >&2
xcrun clang -O2 -fobjc-arc -I. -I"$ui/Native" -Wl,-dead_strip "$here/timer.m" -DR6_BLOOD_TESTS "$ui"/Native/{Measure,ShortcutStorage}.m \
    liboutline.a -framework AppKit -framework CoreText -o "$out"
