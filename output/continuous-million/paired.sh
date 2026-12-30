#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dest="$PWD/output/continuous-million"
out="$PWD/.build/continuous-million"
base="$PWD/.build/workspace-million"
seed="$base/sections.r6workspace"
old="$out/legacy/.build/storage-speed"
new="$out/probe/speed"
mkdir -p "$out"
if [[ ! -d "$seed" ]]; then
  mkdir -p "$base"
  "$new" "$seed" seed
fi
if [[ ! -x "$old" ]]; then bash "$dest/legacy.sh"; fi
tmp=$(mktemp -d "$out/paired.XXXXXX")
trap 'find "$tmp" -depth -delete' EXIT
for mode in old new; do
  cp -cR "$seed" "$tmp/$mode.r6workspace"
  sqlite3 "$tmp/$mode.r6workspace/workspace.sqlite" 'pragma journal_mode=delete;' | grep -qx delete
done
for i in {1..6}; do
    order="old new"
    if ((i%2==0)); then order="new old"; fi
    for mode in $order; do
        if [[ "$mode" == old ]]; then
            "$old" "$tmp/old.r6workspace" >"$dest/old-section-$i.txt"
        else
            "$new" "$tmp/new.r6workspace" >"$dest/section-$i.txt"
        fi
    done
done
for mode in old new; do
  sqlite3 -readonly "$tmp/$mode.r6workspace/workspace.sqlite" > "$dest/$mode-integrity.txt" <<'SQL'
pragma journal_mode;
select count(*),sum(parent_id is not null),sum(content like '%"marks":1%') from rows;
pragma quick_check;
select count(*) from pragma_foreign_key_check;
SQL
  grep -qx '1000000|100|100000' "$dest/$mode-integrity.txt"
  grep -qx ok "$dest/$mode-integrity.txt"
  grep -qx 0 "$dest/$mode-integrity.txt"
done
python3 "$dest/stats.py"
