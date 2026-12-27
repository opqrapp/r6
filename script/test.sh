#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
./script/check_structure.sh
Tests/WorktreeDev/run.sh
Tests/WorktreeDev/sign_checks.sh
Tests/UIVM/payload.sh
python3 -m unittest discover -s Tests/UIVM
if [[ ${GITHUB_ACTIONS:-} != true ]]; then ./script/ui-vm start; fi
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
xcrun swiftc -O -j 8 -swift-version 6 -target arm64-apple-macos15.0 \
  "${highlight_flags[@]}" -import-objc-header .build/checks-core/outline.h \
  "${sources[@]}" .build/checks-core/liboutline.a -o .build/checks
./script/desktop/sign_checks.sh
if [[ ${GITHUB_ACTIONS:-} == true ]]; then
  exec /bin/bash script/ui_vm/run.sh checks "$@"
fi
exec ./script/ui-vm checks "$@"
