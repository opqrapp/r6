#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
./script/build_core.sh --test
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 \
  -import-objc-header .build/outline.h packages/outline-swift/Sources/*.swift \
  App/Editor.swift App/RowLayout.swift App/RowMotion.swift App/Document.swift \
  packages/outline-swift/Tests/*.swift Tests/*.swift .build/liboutline.a -o .build/checks
.build/checks "$@"
