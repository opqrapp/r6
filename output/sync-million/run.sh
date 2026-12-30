#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PATH:$HOME/.blood/bin"
export BLOOD_CC="$(xcrun --find clang)"
export R6_TEST_BIN_DIR="$PWD/.build/sync-million"
mkdir -p "$R6_TEST_BIN_DIR"
(cd apps/server && go build -o "$R6_TEST_BIN_DIR/r6-sync-server" . && go build -o "$R6_TEST_BIN_DIR/r6-test-fixture" ./cmd/r6-test-fixture)
ui="$PWD/apps/desktop/BloodUI"
source "$ui/sources.sh"
desktop_sources "$ui"
out=$(mktemp -d "$R6_TEST_BIN_DIR/test.XXXXXXXX")
trap 'find "$out" -depth -delete' EXIT
cp "${sources[@]}" "$ui/Tests/Integration/sync_fixture.blood" output/sync-million/benchmark.{blood,m} "$out/"
cp -cR "$PWD/.build/workspace-million/sections.r6workspace" "$out/input.r6workspace"
cd "$out"
blood build outline --release --target macos-arm64 --emit staticlib --emit-header outline.h -o liboutline.a
xcrun clang -mmacosx-version-min=15.0 -fobjc-arc -std=c23 -O2 -I. -I"$ui/Native" -Wl,-dead_strip -DR6_BLOOD_TESTS \
    benchmark.m "$ui/Tests/Integration/ServerFixture.m" "$ui"/Native/{Measure,ShortcutStorage,FindText,DocumentImages,Updates,ChannelStorage,LoginListener,AccountStorage}.m \
    "$ui"/Native/Backend/*.m liboutline.a -lsqlite3 -framework AppKit -framework Network -framework Security \
    -framework QuartzCore -framework CoreText -framework ImageIO -framework UniformTypeIdentifiers -o bench
/usr/bin/time -l ./bench "$out/input.r6workspace"
