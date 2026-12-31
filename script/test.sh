#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ " $* " == *" --no-ui "* && $# != 1 ]]; then
  echo '--no-ui는 단독으로 사용하세요.' >&2
  exit 2
fi
./script/check_structure.sh
Tests/Structure/run.sh
Tests/WorktreeDev/run.sh
Tests/WorktreeDev/sign_checks.sh
Tests/DesktopUpdates/run.sh
Tests/UIVM/payload.sh
python3 -m unittest discover -s Tests/UIVM
mkdir -p .build
(cd apps/server && go build -o ../../.build/r6-sync-server . && go build -o ../../.build/r6-test-fixture ./cmd/r6-test-fixture)
if [[ " $* " == *" --sync "* ]]; then
  (cd apps/server && go test ./...)
  python3 apps/server/deploy/test-handoff.py .build/r6-sync-server
fi
./script/performance/macpages/check.sh
./packages/desktop-ui/build.sh --test
./script/build_core.sh --test
./apps/desktop/BloodUI/build.sh --test
./apps/desktop/BloodUI/build.sh --checks
if [[ ${1:-} == --no-ui ]]; then
  echo 'UI 실행 생략 · 검사 프로그램 컴파일 완료'
  exit 0
fi
./script/desktop/sign_checks.sh
exec ./script/ui-native checks "$@"
