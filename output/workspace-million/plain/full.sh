#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
legacy="$PWD/output/speed-billion/legacy"
{
  echo "legacy=$legacy"
  sed -e '1,4d' -e '/^for count in /,$d' "$legacy/run.sh"
  cat <<'END'
for i in {1..6}; do
    if ((i%2)); then ../swift 1000000; ./blood-probe 1000000
    else ./blood-probe 1000000; ../swift 1000000; fi
done
END
} | bash -eu >output/workspace-million/plain/full.csv
