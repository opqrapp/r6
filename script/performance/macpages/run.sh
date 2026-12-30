#!/usr/bin/env bash
# Run via fnox exec -- script/performance/macpages/run.sh from the worktree root.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../../.."
out="$PWD/.build/macpages"
dest="$PWD/output/macpages"
native="$PWD/apps/desktop/BloodUI/Native"
mkdir -p "$out" "$dest/pairs"
xcrun clang -O3 -Wall -Wextra -Werror "$here/../pages/fixture.c" -lsqlite3 -o "$out/fixture"
xcrun clang -O3 -Wall -Wextra -Werror "$here/../pages/verify.c" -lsqlite3 -o "$out/verify"
for size in small billion; do
    pages=40
    if [[ $size == billion ]]; then pages=3906250; fi
    if [[ ! -e "$out/$size.r6pages" ]]; then
        /usr/bin/time -l "$out/fixture" "$out/$size.r6pages" "$pages" > "$out/$size-create.log" 2>&1
    fi
    /usr/bin/time -l "$out/verify" "$out/$size.r6pages" > "$out/$size-verify.log" 2>&1
    grep -q "^verified pages=$pages " "$out/$size-verify.log"
    cp "$out/$size-verify.log" "$dest/"
done
"$here/legacy.sh"
xcrun clang -O2 -fobjc-arc -mmacosx-version-min=15.0 -Wall -Wextra -Werror -I "$native" -I "$here/../memory" \
    "$here/main.m" "$native"/Backend/Page*.m -framework Foundation -lsqlite3 -o "$out/mac"
xcrun clang -O2 -fobjc-arc -mmacosx-version-min=15.0 -Wall -Wextra -Werror -I "$native" \
    "$here/codec.m" "$native/Backend/PageCodec.m" -framework Foundation -o "$out/codec-test"
"$out/codec-test"
# R6Pages opens a writable connection for metadata. Never modify the pristine fixtures.
stage=$(mktemp -d "$out/compare.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
for size in small billion; do
    cp -c "$out/$size.r6pages" "$stage/$size.r6pages"
done
for i in 1 2 3 4 5 6; do
    order="swift mac isolated"
    if ((i%2==0)); then order="isolated mac swift"; fi
    for size in small billion; do
        for model in $order; do
            if [[ $model == isolated ]]; then
                "$out/mac" "$stage/$size.r6pages" --isolated > "$stage/$model-$size-$i.csv"
            else
                "$out/$model" "$stage/$size.r6pages" > "$stage/$model-$size-$i.csv"
            fi
        done
    done
done
python3 "$here/summary.py" "$stage" > "$stage/summary.csv"
mv "$stage/summary.csv" "$dest/"
mv "$stage"/*.csv "$dest/pairs/"
cat "$dest/summary.csv"
