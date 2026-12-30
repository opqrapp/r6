# Compare literal paths, including spaces and regular-expression characters.
binary_pids() {
  # Finder can launch a decomposed path even when the build used composed Hangul.
  local binary
  binary=$(printf '%s' "$1" | iconv -f UTF-8 -t UTF-8-MAC)
  LC_ALL=en_US.UTF-8 ps -axww -o pid=,comm= | iconv -f UTF-8 -t UTF-8-MAC | R6_BINARY="$binary" awk '
    { pid=$1; sub(/^ *[0-9]+ +/, ""); if ($0 == ENVIRON["R6_BINARY"]) print pid }
  '
}

wait_for_exit() {
  local pids
  for _ in {1..50}; do
    pids=$(binary_pids "$1")
    [[ -n "$pids" ]] || return 0
    sleep 0.1
  done
  echo "아직 종료되지 않았습니다. 저장 중인 창을 확인하고 다시 실행하세요. $1" >&2
  exit 1
}

# Ask AppKit to finish pending input and save changes before replacing this build.
stop_app_at_path() {
  local app_binary="$1/Contents/MacOS/r6" pids
  pids=$(binary_pids "$app_binary")
  if [[ -n "$pids" ]]; then
    (
      local stage
      stage=$(mktemp -d "${TMPDIR:-/tmp}/r6-stop.XXXXXXXX")
      trap 'rm -f "$stage/stop"; rmdir "$stage"' EXIT
      xcrun clang -fobjc-arc -framework AppKit script/stop_app.m -o "$stage/stop"
      "$stage/stop" "$1"
    )
    wait_for_exit "$app_binary"
  fi
  if [[ $linked_dev == true ]]; then wait_for_exit "$1/Contents/Helpers/r6-sync-server"; fi
}

# Previous builds share the same worktree data and helper server.
stop_app() {
  local name="${1##*/}" prefix legacy
  stop_app_at_path "$1"
  for prefix in Spacer PadoPado 파도파도 r6; do
    legacy="${1%/*}/$prefix${name#dotbeam}"
    if [[ -d "$legacy" ]]; then stop_app_at_path "$legacy"; fi
  done
}
