#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
./script/check_structure.sh
Tests/WorktreeDev/run.sh
if [[ " $* " == *" --sync "* ]]; then
  mkdir -p .build
  (cd apps/server && go test ./... && go build -o ../../.build/r6-sync-server .)
  python3 apps/server/deploy/test-handoff.py .build/r6-sync-server
fi
./script/build_core.sh --test
source ./script/swift_sources.sh
collect_swift_sources checks
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 \
  -import-objc-header .build/outline.h "${sources[@]}" .build/liboutline.a -o .build/checks
.build/checks "$@"
Tests/WorktreeDev/profiles.sh "$@"
