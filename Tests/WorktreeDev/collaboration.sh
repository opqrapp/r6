#!/usr/bin/env bash
# Launch two independent test accounts on an isolated, loopback-only server.
set -euo pipefail
cd -P "$(dirname "$0")/../.."
source ./script/dev_worktree.sh
if [[ $linked_dev != true ]]; then
  echo "추가 워크트리에서 실행하세요." >&2
  exit 1
fi
bundle="$PWD/dist/demo/PadoPado Collaboration Demo.app"
contents="$bundle/Contents"
source ./script/stop_app.sh
stop_app "$bundle"
./script/build_core.sh
source ./script/swift_sources.sh
build_swift_highlight
collect_swift_sources replay Tests/WorktreeDev/Collaboration/main.swift
sources+=(apps/desktop/Tests/Workspace/Sync/SyncServerFixture.swift)
mkdir -p "$contents/MacOS" "$contents/Helpers"
copy_desktop_resources "$contents/Resources" dev
xcrun swiftc -Onone -j 8 -swift-version 6 -target arm64-apple-macos15.0 -module-name R6Demo \
  "${highlight_flags[@]}" -import-objc-header .build/outline.h "${sources[@]}" .build/liboutline.a \
  -o "$contents/MacOS/r6"
(cd apps/server && go build -o "$contents/Helpers/r6-sync-server" . &&
  go build -o "$contents/Helpers/r6-test-fixture" ./cmd/r6-test-fixture)
info="$contents/Info.plist"
identifier="com.opqrapp.r6.dev.$(worktree_dev_id demo).sync"
cp apps/desktop/Info.plist "$info"
plutil -replace CFBundleIdentifier -string "$identifier" "$info"
scheme="r6-$(echo "$identifier" | tr '[:upper:]' '[:lower:]')"
plutil -replace CFBundleURLTypes.0.CFBundleURLSchemes -json "[\"$scheme\"]" "$info"
plutil -replace CFBundleName -string "파도파도 협업 데모" "$info"
plutil -replace CFBundleDisplayName -string "파도파도 협업 데모" "$info"
plutil -remove CFBundleDocumentTypes "$info"
plutil -remove UTExportedTypeDeclarations "$info"
codesign --force --sign - "$contents/Helpers/r6-sync-server" "$contents/Helpers/r6-test-fixture"
codesign --force --sign - "$bundle"
printf '데모 데이터 위치\n%s\n' "$HOME/Library/Application Support/$identifier"
open "$bundle"
