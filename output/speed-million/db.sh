#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dest="$PWD/output/speed-million"
work="$PWD/.build/million"
mkdir -p "$work"
old=$(mktemp -d "$work/old.XXXXXXXX")
trap 'find "$old" -depth -delete' EXIT
git archive 69264ddd | tar xf - -C "$old"
cp -R "$dest/db/old" "$old/speed"
bash "$old/speed/build.sh"
bash "$dest/db/build.sh"
for i in 1 2; do
    order="old new"
    if [[ $i == 2 ]]; then order="new old"; fi
    for model in $order; do
        exe="$old/.build/storage-speed"
        if [[ $model == new ]]; then exe="$work/db/speed"; fi
        /usr/bin/time -l "$exe" > "$dest/db-$model-$i.txt" 2> "$dest/db-$model-$i.time"
    done
done
