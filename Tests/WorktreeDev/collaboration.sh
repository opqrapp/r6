#!/usr/bin/env bash
# Build the requested demo with its own accounts and a loopback-only server.
set -euo pipefail
cd -P "$(dirname "$0")/../.."
source ./script/dev_worktree.sh
if [[ $linked_dev != true ]]; then
  echo "추가 워크트리에서 실행하세요." >&2
  exit 1
fi
mode=demo
title="스페이서 협업 데모"
bundle="$PWD/dist/demo/Spacer Collaboration Demo.app"
if [[ ${1:-} == --requests ]]; then
  shift
  mode=requests
  title="스페이서 할당 데모"
  bundle="$PWD/dist/demo/Spacer Requests Demo.app"
fi
if [[ $# -gt 1 || ( $# -eq 1 && $1 != --build ) ]]; then
  echo "usage: $0 [--requests] [--build]" >&2
  exit 2
fi
source ./script/stop_app.sh
source ./Tests/WorktreeDev/demo.sh
build="$PWD/.build/worktree-demo/$mode"
build_demo "$mode" "$build"
stop_app "$bundle"
identifier="com.opqrapp.r6.dev.$(worktree_dev_id "$mode").sync"
package_demo "$build" "$bundle" "$identifier" "$title" "$mode"
printf '데모 데이터 위치\n%s\n' "$HOME/Library/Application Support/$identifier"
echo "$bundle"
if [[ $# == 0 ]]; then open "$bundle"; fi
