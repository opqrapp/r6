#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${1:-} == dev ]]; then
  [[ $# == 2 && $2 == run ]] || { echo "usage: $0 dev run" >&2; exit 2; }
  source ./script/dev_worktree.sh
  if [[ $linked_dev == true ]]; then
    echo "dev 서버는 원본 체크아웃 전용입니다. 여기서는 ./script/build_and_run.sh --with-sync 를 사용하세요." >&2
    exit 2
  fi
  mkdir -p .build
  (cd apps/server && go build -o ../../.build/r6-sync-server .)
  exec fnox exec -- .build/r6-sync-server -addr 127.0.0.1:8787 -data "$PWD/.build/dev-data"
fi
exec uv run --script script/ops/server.py "$@"
