#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
exec ./apps/desktop/BloodUI/core.sh --test \
    -k presence -k 'view, edit, compose and idle' -k 'peer display' -k 'background viewer lists' \
    -k 'committed Korean selection' -k 'following a peer'
