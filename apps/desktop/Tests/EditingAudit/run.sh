#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
./script/build_core.sh
source ./script/swift_sources.sh
build_swift_highlight
collect_swift_sources audit
xcrun swiftc -O -j 8 -swift-version 6 -target arm64-apple-macos15.0 \
  "${highlight_flags[@]}" -import-objc-header .build/outline.h "${sources[@]}" .build/liboutline.a -o .build/editing-audit
exec ./script/ui-native audit "$@"
