#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
exec ./apps/desktop/BloodUI/core.sh --test \
    -k 'web links' -k 'manual link' -k 'shared link across' -k 'duplicate URLs' \
    -k 'selection toolbar' -k 'selection link' -k 'recent style'
