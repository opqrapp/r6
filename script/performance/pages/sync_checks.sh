#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
native=apps/desktop/BloodUI/Native
mkdir -p .build/pages
out=$(mktemp -d "$PWD/.build/pages/check-sync.XXXXXXXX")
trap 'rm -f "$out/check"; rmdir "$out"' EXIT
xcrun clang -Wall -Wextra -Werror -O2 -std=c23 -fobjc-arc -mmacosx-version-min=15.0 -I"$native" \
    "$native"/Backend/Page*.m script/performance/pages/sync_checks.m \
    -lsqlite3 -framework Foundation -o "$out/check"
"$out/check"
