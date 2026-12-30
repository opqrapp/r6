#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PATH:$HOME/.blood/bin"
stage=$(mktemp -d "${TMPDIR:-/tmp}/r6-updates.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
for file in packages/outline/*.blood; do
    [[ $file == *_tests.blood ]] || cp "$file" "$stage/"
done
cp apps/desktop/BloodUI/{Core/package,Services/update_*}.blood "$stage/"
(cd "$stage"; blood test --release)
