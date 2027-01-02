#!/usr/bin/env bash
# fnox exec -- script/performance/trash_panel/run.sh [git-revision]
set -euo pipefail
cd "$(dirname "$0")/../../.."
here="$PWD/script/performance/trash_panel"
stage=$(mktemp -d "${TMPDIR:-/tmp}/trash-bench.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
paths=(apps/desktop/BloodUI packages/outline packages/desktop-ui docs/ui-glossary.md)
if [[ $# == 1 ]]; then
    git archive "$1" "${paths[@]}" | tar -x -C "$stage"
elif [[ $# == 0 ]]; then
    tar -cf - "${paths[@]}" | tar -x -C "$stage"
else
    exit 2
fi
cd "$stage/apps/desktop/BloodUI"
cp "$here/probe.blood" Tests/Integration/trash_benchmark.blood
# Mirror where archive_response requests the catalog, without running a native event loop.
deferred=false
if grep -q 'app.restore_refresh = true' Scene/archive_commands.blood; then deferred=true; fi
printf '\npriv fn bench_defers_catalog() -> bool { %s }\n' "$deferred" >> Tests/Integration/trash_benchmark.blood
cat "$here/timer.m" >> Tests/Driver/WorktreeFixture.m
BLOOD_NO_VERDICT_CACHE=1 ./core.sh --test -k 'trash panel disk benchmark' --timeout 180 --show-output
