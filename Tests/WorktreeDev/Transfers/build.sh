#!/usr/bin/env bash
# Build isolated, pre-populated transfer demos without opening any windows.
set -euo pipefail
cd -P "$(dirname "$0")/../../.."
source ./script/dev_worktree.sh
[[ $linked_dev == true ]] || { echo "추가 워크트리에서 실행하세요." >&2; exit 1; }
source ./Tests/WorktreeDev/demo.sh
build="$PWD/.build/worktree-demo/transfer"
build_demo transfer "$build"
mkdir -p dist

# A new set on each build preserves every existing demo's edits.
out=$(mktemp -d "$PWD/dist/transfers-XXXXXXXX")
make_example() {
  local key="$1" name="$2" title="$3"
  local bundle="$out/$name.app"
  local id="com.opqrapp.r6.dev.$(uuidgen).sync"
  package_demo "$build" "$bundle" "$id" "$title" transfer "$key"
  "$bundle/Contents/MacOS/r6" --prepare
  echo "$bundle"
}
make_example personal "01 Personal to Team" "개인에서 팀으로"
make_example team "02 Team to Personal" "팀에서 개인으로"
make_example organizations "03 Team to Team" "다른 팀으로"
make_example approval "04 Approval" "멤버와 관리자"
make_example shared "05 Shared" "외부 공유 차단"
make_example sameTeam "06 Same Team" "같은 팀 안에서"
