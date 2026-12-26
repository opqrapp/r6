# Compare literal paths, including spaces and regular-expression characters.
binary_pids() {
  ps -axww -o pid=,comm= | R6_BINARY="$1" awk '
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
stop_app() {
  local app_binary="$1/Contents/MacOS/r6" pids
  pids=$(binary_pids "$app_binary")
  if [[ -n "$pids" ]]; then
    xcrun swift -e 'import AppKit
      for app in NSWorkspace.shared.runningApplications
        where app.bundleURL?.path == CommandLine.arguments[1] { app.terminate() }' "$1"
    wait_for_exit "$app_binary"
  fi
  if [[ $linked_dev == true ]]; then wait_for_exit "$1/Contents/Helpers/r6-sync-server"; fi
}
