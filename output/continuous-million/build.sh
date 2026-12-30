#!/bin/bash
set -euo pipefail
export PATH="$PATH:$HOME/.blood/bin"
ui="$PWD/apps/desktop/BloodUI"
source "$ui/sources.sh"
desktop_sources "$ui"
out="$PWD/.build/continuous-million/probe"
mkdir -p "$out"
cp "${sources[@]}" output/continuous-million/probe/speed.{blood,m} "$out/"
cd "$out"
BLOOD_CC="$(xcrun --find clang)" blood build outline --release --target macos-arm64 --emit staticlib --emit-header outline.h -o liboutline.a
xcrun clang -mmacosx-version-min=15.0 -fobjc-arc -std=c23 -O2 -I. -I"$ui/Native" -Wl,-dead_strip -DR6_BLOOD_UNIT \
    speed.m "$ui"/Native/{Measure,ShortcutStorage,FindText,DocumentImages,Updates,ChannelStorage,LoginListener,AccountStorage}.m \
    "$ui"/Native/Backend/*.m liboutline.a -lsqlite3 -framework AppKit -framework Network -framework Security \
    -framework QuartzCore -framework CoreText -framework ImageIO -framework UniformTypeIdentifiers -o speed
