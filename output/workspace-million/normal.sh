#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dest="$PWD/output/workspace-million/plain"
sed 's|>output/speed-million/full.csv|>output/workspace-million/plain/full.csv|' output/speed-million/full.sh >"$dest/full.sh"
sed -i '' 's|/../.."|/../../.."|' "$dest/full.sh"
bash "$dest/full.sh"
bash output/speed-million/db/build.sh
for i in 1 2; do
    /usr/bin/time -l .build/million/db/speed >"$dest/db-new-$i.txt" 2>"$dest/db-new-$i.time"
done
cp output/speed-million/db-old-* "$dest/"
cp output/speed-million/stats.py "$dest/stats.py"
sed -i '' '/^with open("durable-summary.csv"/,/^if Path(.*file-old-6.txt.*exists():/{ /^if Path(.*file-old-6.txt.*exists():/!d; }' "$dest/stats.py"
python3 "$dest/stats.py" >"$dest/comparison.csv"
