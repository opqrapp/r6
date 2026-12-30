#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out="$PWD/.build/macpages"
native=apps/desktop/BloodUI/Native
stage=$(mktemp -d "$out/durable.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
xcrun clang -O2 -Wall -Wextra -Werror -fobjc-arc -I"$native" "$native"/Backend/Page*.m \
  script/performance/macpages/durable.m -framework Foundation -lsqlite3 -o "$stage/check"
mkdir -p output/macpages
for size in "${@:-small}"; do
    [[ "$size" == small || "$size" == billion ]]
    cp -c "$out/$size.r6pages" "$stage/source.r6pages"
    "$stage/check" "$stage/source.r6pages" "$stage/peer.r6pages" > "$stage/data.csv"
    mv "$stage/data.csv" "output/macpages/$size-durable.csv"
    rm "$stage/source.r6pages" "$stage/peer.r6pages"
done
