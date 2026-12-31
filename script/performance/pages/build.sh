#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../../.."
export BLOOD_CC="$(xcrun --find clang)"
export PATH="$(dirname "$BLOOD_CC"):$PATH:$HOME/.blood/bin"
ui="$PWD/apps/desktop/BloodUI"
source "$ui/sources.sh"
desktop_sources "$ui"
mkdir -p .build/pages
out="$PWD/.build/pages"
stage=$(mktemp -d "$out/stage.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
xcrun clang -O3 -Wall -Werror "$here/fixture.c" -lsqlite3 -o "$out/fixture"
check_blood_basenames "${sources[@]}" "$here/probe.blood" "$here/text.blood"
cp "${sources[@]}" "$here/probe.blood" "$here/text.blood" "$stage/"
stage_command_codes "$ui" "$stage"
cd "$stage"
blood build outline --release --target macos-arm64 --emit staticlib --emit-header outline.h -o liboutline.a
xcrun clang -O2 -fobjc-arc -I. -Wl,-dead_strip "$here/probe.m" "$ui/Native/Measure.m" \
    liboutline.a -framework AppKit -framework CoreText -lsqlite3 -o "$out/probe"
xcrun clang -O2 -I. -Wl,-dead_strip "$here/text.c" liboutline.a -lsqlite3 -o "$out/text"
xcrun clang -O3 -Wall -Wextra -Werror "$here/verify.c" -lsqlite3 -o "$out/verify"
