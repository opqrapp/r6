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
  oauth="$HOME/.config/r6/google-oauth-dev.json"
  [[ -s "$oauth" ]] || { echo "개발용 Google Desktop OAuth JSON을 $oauth 에 저장하세요." >&2; exit 1; }
  (cd apps/server && go build -o ../../.build/r6-sync-server .)
  fnox_command=(fnox)
  if ! command -v fnox >/dev/null; then fnox_command=(mise exec -- fnox); fi
  exec "${fnox_command[@]}" exec -- .build/r6-sync-server -dev-feedback -google-oauth "$oauth" -addr 127.0.0.1:8787 -data "$PWD/.build/dev-data"
fi
exec uv run --script script/ops/server.py "$@"
