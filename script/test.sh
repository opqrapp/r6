#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
./script/check_structure.sh
./script/build_core.sh --test
source ./script/swift_sources.sh
collect_swift_sources checks
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 \
  -import-objc-header .build/outline.h "${sources[@]}" .build/liboutline.a -o .build/checks
.build/checks "$@"
