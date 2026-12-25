#!/usr/bin/env bash
set -euo pipefail
[[ $# == 1 && ( $1 == beta || $1 == prod ) ]] || { echo "usage: $0 beta|prod" >&2; exit 2; }
exec "$(dirname "$0")/server.sh" "$1" deploy
