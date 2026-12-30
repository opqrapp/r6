#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dest="$PWD/output/speed-million"
here="$PWD/script/performance/macpages"
native="$PWD/apps/desktop/BloodUI/Native"
mkdir -p .build/million "$dest/pairs"
out=$(mktemp -d "$PWD/.build/million/pages.XXXXXXXX")
trap 'find "$out" -depth -delete' EXIT
sed 's/ \&\& total % 256 == 0//' "$here/measure.h" > "$out/measure.h"
sed -e 's/ \&\& total % 256 == 0//' -e "s/prefix.utf16.count == 30/prefix.utf16.count >= 30/" output/macpages/legacy/main.swift > "$out/main.swift"
sed 's/ \&\& total % 256 == 0//' "$here/durable.m" > "$out/durable.m"
cp "$here/main.m" "$out/"
sed -e "s|^here=.*|here=$here|" -e "s|^driver=.*|driver=$out/main.swift|" -e "s|^out=.*|out=$out|" -e 's/-I "$here" /-I "$out" /' "$here/legacy.sh" | bash -eu
for test in main durable import; do
    src="$out/$test.m"
    if [[ $test == import ]]; then src="$dest/import.m"; fi
    xcrun clang -O2 -fobjc-arc -mmacosx-version-min=15.0 -Wall -Wextra -Werror -I "$native" -I "$here/../memory" \
        "$src" "$native"/Backend/Page*.m -framework Foundation -lsqlite3 -o "$out/$test"
done
cd "$out"
python3 - <<'PY'
with open('source.txt','wb') as f:
    prefix='다음 회의 준비다음 회의 준비다음 회의 준비기록 번호 '.encode()
    for i in range(1000000):
        f.write(prefix+b'%010d\n'%i)
PY
for i in {1..6}; do
    "$out/import" source.txt "$i.r6pages" > "$dest/import-$i.csv"
    if [[ $i == 1 ]]; then
        stat -f '%N %z' source.txt 1.r6pages
        python3 - <<'PY'
import sqlite3
db=sqlite3.connect('1.r6pages')
n=0
with open('source.txt','rb') as f:
    for k,p,b in db.execute('select id,prefix,body from pages order by id'):
        assert k*256==n
        for line in b.split('\n'):
            assert (p+line+'\n').encode()==f.readline()
            n+=1
    assert n==1000000 and not f.read()
print('Verified all',n,'rows')
PY
    fi
    order="swift mac isolated"
    if ((i%2==0)); then order="isolated mac swift"; fi
    for mode in $order; do
        case "$mode" in
        swift) ./swift "$i.r6pages";;
        mac) ./main "$i.r6pages";;
        isolated) ./main "$i.r6pages" --isolated;;
        esac > "$dest/pairs/$mode-million-$i.csv"
    done
    ./durable "$i.r6pages" "peer-$i.r6pages" > "$dest/durable-$i.csv"
done
sed 's/(("small", 10240), ("billion", 1_000_000_000))/(("million", 1000000),)/' "$here/summary.py" | python3 - "$dest/pairs" > "$dest/summary.csv"
cat "$dest/summary.csv"
