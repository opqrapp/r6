#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export BLOOD_CC="$(xcrun --find clang)"
./script/build_core.sh
source script/swift_sources.sh
build_swift_highlight
collect_swift_sources replay speed/main.swift
xcrun swiftc -O -j 8 -whole-module-optimization -num-threads 8 -swift-version 6 -target arm64-apple-macos15.0 \
  "${highlight_flags[@]}" -import-objc-header .build/outline.h \
  "${sources[@]}" .build/liboutline.a -o .build/storage-speed
