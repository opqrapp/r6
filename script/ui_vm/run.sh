#!/bin/bash
# Run from the native checkout or the optional guest payload root.
set -euo pipefail
mode=$1
shift
home=$(mktemp -d "$PWD/.build/checks-home.XXXXXXXX")
trap 'find "$home" -depth -delete' EXIT

case "$mode" in
  checks)
    checks=(.build/checks)
    if [[ " $* " == *" --history-memory "* ]]; then checks=(/usr/bin/time -l .build/checks); fi
    # Keep completed checks visible when a later precondition stops the process.
    STDBUF1=L CFFIXED_USER_HOME="$home" "${checks[@]}" "$@"
    /bin/bash Tests/WorktreeDev/profiles.sh "$@" ;;
  audit) STDBUF1=L CFFIXED_USER_HOME="$home" .build/editing-audit "$@" ;;
  *) echo "알 수 없는 UI 검사 종류입니다. $mode" >&2; exit 2 ;;
esac
