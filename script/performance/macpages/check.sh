#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
native=apps/desktop/BloodUI/Native
mkdir -p .build/macpages
stage=$(mktemp -d "$PWD/.build/macpages/check.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
flags=(-Wall -Wextra -Werror -O2 -std=c23 -fobjc-arc -mmacosx-version-min=15.0 -I"$native")
for src in "$native"/Backend/Page*.m; do
    xcrun clang "${flags[@]}" -c "$src" -o "$stage/$(basename "$src").o"
done
for test in script/performance/macpages/{codec,import_checks}.m script/performance/pages/sync_checks.m; do
    xcrun clang "${flags[@]}" "$stage"/*.o "$test" -lsqlite3 -framework Foundation -o "$stage/check"
    "$stage/check"
done
