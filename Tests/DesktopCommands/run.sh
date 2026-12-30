#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
exec ./apps/desktop/BloodUI/core.sh --test \
    -k shortcut -k 'when compiles' -k 'when accepts' -k 'when rejects' \
    -k palette -k 'default keyboard commands' -k 'recording rejects collisions'
