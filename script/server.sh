#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${1:-} == dev ]]; then
  [[ $# == 2 && $2 == run ]] || { echo "usage: $0 dev run" >&2; exit 2; }
  mkdir -p .build
  (cd apps/server && go build -o ../../.build/r6-sync-server .)
  exec fnox exec -- .build/r6-sync-server -addr 127.0.0.1:8787 -data "$PWD/.build/dev-data"
fi
exec uv run --script script/ops/server.py "$@"
