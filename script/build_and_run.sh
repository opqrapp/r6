#!/usr/bin/env bash
set -euo pipefail
cd -P "$(dirname "$0")/.."
usage() {
  echo "usage: $0 [--channel dev|beta|prod] [--with-sync] [run|--build|--verify|--debug|--logs|--telemetry]" >&2
  echo "       $0 --stop" >&2
  exit 2
}

channel=
mode=
with_sync=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --channel)
      [[ -z "$channel" && -n "${2:-}" ]] || usage
      channel="$2"
      shift ;;
    --with-sync)
      [[ $with_sync == false ]] || usage
      with_sync=true ;;
    run|--build|--verify|--debug|--logs|--telemetry|--stop)
      [[ -z "$mode" ]] || usage
      mode="$1" ;;
    *) usage ;;
  esac
  shift
done
channel="${channel:-dev}"
linked_dev=false
case "$channel" in
  dev) name="r6 Dev"; source ./script/dev_worktree.sh ;;
  beta) name="r6 Beta" ;;
  prod) name="r6" ;;
  *) usage ;;
esac
if [[ $with_sync == true || $mode == --stop ]]; then
  if [[ $linked_dev == false ]]; then
    echo "--with-sync와 --stop은 추가 워크트리의 dev 앱에서만 사용할 수 있습니다." >&2
    exit 2
  fi
  [[ $mode != --stop || $with_sync == false ]] || usage
fi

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

identifier="com.opqrapp.r6.$channel"
bundle="$PWD/dist/$channel/$name.app"
sync_bundle="$PWD/dist/dev-sync/r6 Dev Sync.app"
if [[ $mode == --stop ]]; then
  stop_app "$bundle"
  stop_app "$sync_bundle"
  if [[ -f "$dev_git_dir/r6-dev-id" ]]; then
    directory="$HOME/Library/Application Support/$identifier.$(worktree_dev_id)"
    printf '보존한 데이터 위치\n%s\n%s\n' "$directory" "$directory.sync"
  fi
  exit 0
fi
if [[ $linked_dev == true ]]; then
  identifier="$identifier.$(worktree_dev_id)"
  if [[ $with_sync == true ]]; then
    identifier="$identifier.sync"
    bundle="$sync_bundle"
    name="$name Sync"
  fi
  name="$name · ${PWD##*/}"
fi
binary="$bundle/Contents/MacOS/r6"
stop_app "$bundle"
./script/build_core.sh

source ./script/swift_sources.sh
build_swift_highlight
collect_swift_sources app
mkdir -p .build/swift
# swiftc needs stable paths for the module build record and each source's outputs.
/usr/bin/jq -n --args '
  reduce $ARGS.positional[] as $source (
    {"": {"swift-dependencies": ".build/swift/R6.swiftdeps"}};
    (".build/swift/" + ($source | split("/") | last)) as $base |
    .[$source] = {"object": "\($base).o", "swift-dependencies": "\($base).swiftdeps"}
  )
' "${sources[@]}" > .build/swift/outputs.json
xcrun swiftc -Onone -j 8 -incremental -output-file-map .build/swift/outputs.json \
  -swift-version 6 -target arm64-apple-macos15.0 -module-name R6 \
  "${highlight_flags[@]}" -import-objc-header .build/outline.h "${sources[@]}" .build/liboutline.a -o .build/r6

mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
copy_desktop_resources "$bundle/Contents/Resources"
info="$bundle/Contents/Info.plist"
cp apps/desktop/Info.plist "$info"
plutil -replace CFBundleIdentifier -string "$identifier" "$info"
plutil -replace CFBundleName -string "$name" "$info"
if [[ $linked_dev == true || $channel == beta ]]; then
  for type in 0 1; do
    plutil -replace "CFBundleDocumentTypes.$type.LSHandlerRank" -string Alternate "$info"
  done
fi
cp .build/r6 "$binary"
if [[ $linked_dev == true ]]; then
  helper="$bundle/Contents/Helpers/r6-sync-server"
  mkdir -p "$bundle/Contents/Helpers"
  (cd apps/server && go build -o "$helper" .)
  codesign --force --sign - "$helper"
fi
codesign --force --sign - "$bundle"
case "$mode" in
  --build) exit ;;
  --debug) exec lldb -- "$binary" ;;
esac
/usr/bin/open -n "$bundle"
case "$mode" in
  --verify)
    sleep 1
    pids=$(binary_pids "$binary")
    [[ -n "$pids" ]] || { echo "$name 실행을 확인하지 못했습니다." >&2; exit 1; }
    if [[ $linked_dev == true ]]; then
      server_pids=$(binary_pids "$helper")
      [[ -n "$server_pids" ]] || { echo "$name 전용 서버 실행을 확인하지 못했습니다." >&2; exit 1; }
    fi
    echo "$pids" ;;
  --logs) /usr/bin/log stream --info --style compact --predicate "processImagePath == \"$binary\"" ;;
  --telemetry) /usr/bin/log stream --info --style compact --predicate "subsystem == \"$identifier\"" ;;
esac
