#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ " $* " == *" --no-ui "* && $# != 1 ]]; then
  echo '--no-ui는 단독으로 사용하세요.' >&2
  exit 2
fi
./script/check_structure.sh
Tests/WorktreeDev/run.sh
Tests/WorktreeDev/sign_checks.sh
Tests/DesktopCommands/run.sh
Tests/DesktopPresence/run.sh
Tests/DesktopUpdates/run.sh
Tests/WebLinks/run.sh
Tests/UIVM/payload.sh
python3 -m unittest discover -s Tests/UIVM
mkdir -p .build
(cd apps/server && go build -o ../../.build/r6-sync-server . && go build -o ../../.build/r6-test-fixture ./cmd/r6-test-fixture)
if [[ " $* " == *" --sync "* ]]; then
  (cd apps/server && go test ./...)
  python3 apps/server/deploy/test-handoff.py .build/r6-sync-server
fi
./script/build_core.sh --test
./apps/desktop/BloodUI/build.sh --test
source ./script/swift_sources.sh
build_swift_highlight
collect_swift_sources checks
optimization=(-O)
if [[ ${1:-} == --no-ui ]]; then
  # Batch the compile-only checks. Swift needs an explicit path for each object to link them.
  mkdir -p .build/checks-objects
  /usr/bin/jq -n --args '
    reduce $ARGS.positional[] as $file ({};
      .[$file]={"object":(".build/checks-objects/"+($file | split("/") | last)+".o")})
  ' "${sources[@]}" > .build/checks-objects/map.json
  optimization=(-Onone -enable-batch-mode -driver-batch-count 8 -output-file-map .build/checks-objects/map.json)
fi
xcrun swiftc "${optimization[@]}" -j 8 -swift-version 6 -target arm64-apple-macos15.0 \
  "${highlight_flags[@]}" -import-objc-header .build/checks-core/outline.h \
  "${sources[@]}" .build/checks-core/liboutline.a -o .build/checks
if [[ ${1:-} == --no-ui ]]; then
  echo 'UI 실행 생략 · 검사 프로그램 컴파일 완료'
  exit 0
fi
./script/desktop/sign_checks.sh
exec ./script/ui-native checks "$@"
