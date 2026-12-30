#!/bin/bash
set -eu
out="$PWD/../../.build/million"
mkdir -p "$out"
old=$(mktemp -d "$out/server-legacy.XXXXXXXX")
git archive 69264ddd . | tar xf - -C "$old"
cp million_sync_test.go "$old"
(cd "$old"; go test -c -o "$out/remote-old.test" .)
go test -c -o "$out/remote-new.test" .
run() {
  R6_TEST_MILLION="$2" /usr/bin/time -l "$out/remote-$1.test" -test.run '^TestMillionSync$' -test.v >"$out/remote-$1-$2-$3.log" 2>&1
}
run old 1 1 && exit 1
grep 'HTTP 413 on event 62' "$out/remote-old-1-1.log"
for i in 1 2 3; do
 if [[ $i = 2 ]]; then order="new old"; else order="old new"; fi
 for mode in $order; do run "$mode" baseline "$i"; done
done
run new 1 1
dest=$(cd "$(dirname "$0")" && pwd)
cp "$out"/remote-{new,old}-{baseline-*,1-1}.log "$dest/"
