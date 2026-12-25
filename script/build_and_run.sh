#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-run}"
case "$mode" in
  run|--build|--verify|--debug|--logs|--telemetry) ;;
  *) echo "usage: $0 [--build|--verify|--debug|--logs|--telemetry]" >&2; exit 2 ;;
esac
bundle="$PWD/dist/r6.app"
binary="$bundle/Contents/MacOS/r6"
# Ask AppKit to finish pending input and save changes before replacing this build.
if pgrep -fx "$binary" >/dev/null; then
  xcrun swift -e 'import AppKit
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.opqrapp.r6")
      where app.bundleURL?.path == CommandLine.arguments[1] { app.terminate() }' "$bundle"
  for _ in {1..20}; do
    pgrep -fx "$binary" >/dev/null || break
    sleep 0.1
  done
  if pgrep -fx "$binary" >/dev/null; then
    echo "편집 중인 r6 창을 닫은 후 다시 실행하세요." >&2
    exit 1
  fi
fi
./script/build_core.sh
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -module-name R6 \
  -import-objc-header .build/outline.h packages/outline-swift/Sources/*.swift \
  apps/desktop/Sources/*.swift apps/desktop/main.swift .build/liboutline.a -o .build/r6
mkdir -p "$bundle/Contents/MacOS"
cp apps/desktop/Info.plist "$bundle/Contents/"
cp .build/r6 "$binary"
codesign --force --sign - "$bundle"
case "$mode" in
  --build) exit ;;
  --debug) exec lldb -- "$binary" ;;
esac
/usr/bin/open -n "$bundle"
case "$mode" in
  --verify) sleep 1; pgrep -fx "$binary" ;;
  --logs) /usr/bin/log stream --info --style compact --predicate 'process == "r6"' ;;
  --telemetry) /usr/bin/log stream --info --style compact --predicate 'subsystem == "com.opqrapp.r6"' ;;
esac
