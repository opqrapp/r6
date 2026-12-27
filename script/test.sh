#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
./script/check_structure.sh
Tests/WorktreeDev/run.sh
Tests/WorktreeDev/sign_checks.sh
mkdir -p .build
(cd apps/server && go build -o ../../.build/r6-sync-server . && go build -o ../../.build/r6-test-fixture ./cmd/r6-test-fixture)
if [[ " $* " == *" --sync "* ]]; then
  (cd apps/server && go test ./...)
  python3 apps/server/deploy/test-handoff.py .build/r6-sync-server
fi
./script/build_core.sh --test
source ./script/swift_sources.sh
build_swift_highlight
collect_swift_sources checks
xcrun swiftc -O -assert-config Debug -gline-tables-only -j 8 -swift-version 6 -target arm64-apple-macos15.0 \
  "${highlight_flags[@]}" -import-objc-header .build/checks-core/outline.h \
  "${sources[@]}" .build/checks-core/liboutline.a -o .build/checks
./script/desktop/sign_checks.sh
home=$(mktemp -d "$PWD/.build/checks-home.XXXXXXXX")
trap 'find "$home" -depth -delete' EXIT
CFFIXED_USER_HOME="$home" .build/checks "$@"
Tests/WorktreeDev/profiles.sh "$@"
