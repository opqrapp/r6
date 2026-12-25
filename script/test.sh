#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
./script/build_core.sh --test
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 \
  -import-objc-header .build/outline.h packages/outline-swift/Sources/*.swift \
  apps/desktop/Sources/*.swift \
  packages/outline-swift/Tests/*.swift apps/desktop/Tests/*.swift .build/liboutline.a -o .build/checks
.build/checks "$@"
