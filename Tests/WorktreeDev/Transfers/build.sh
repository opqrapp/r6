#!/usr/bin/env bash
# Build isolated, pre-populated transfer demos without opening any windows.
set -euo pipefail
cd -P "$(dirname "$0")/../../.."
source ./script/dev_worktree.sh
[[ $linked_dev == true ]] || { echo "추가 워크트리에서 실행하세요." >&2; exit 1; }
source ./script/swift_sources.sh
demo=Tests/WorktreeDev/Transfers
build=.build/transfer-demo
mkdir -p "$build" dist
./script/build_core.sh
build_swift_highlight
collect_swift_sources replay "$demo/main.swift"
# Compile demo-only extensions in the declaring file's scope. Keep the app and
# the desktop checks free of fixture login code.
auth=apps/desktop/Sources/Auth/AuthSession.swift
application=apps/desktop/Sources/Workspace/WorkspaceApplication.swift
cat "$auth" "$application" "$demo/DemoSession.swift" > "$build/Session.swift"
inputs=()
for input in "${sources[@]}"; do
  if [[ $input != "$auth" && $input != "$application" ]]; then inputs+=("$input"); fi
done
inputs+=("$build/Session.swift" apps/desktop/Tests/Workspace/Sync/SyncServerFixture.swift
         "$demo/TransferExample.swift" "$demo/TransferSetup.swift")
xcrun swiftc -Onone -whole-module-optimization -num-threads 6 -swift-version 6 \
  -target arm64-apple-macos15.0 -module-name TransferDemo "${highlight_flags[@]}" \
  -import-objc-header .build/outline.h "${inputs[@]}" .build/liboutline.a -o "$build/r6"
(
  cd apps/server
  go build -o "../../$build/r6-sync-server" .
  go build -o "../../$build/r6-test-fixture" ./cmd/r6-test-fixture
)

# A new set on each build preserves every existing demo's edits.
out=$(mktemp -d "$PWD/dist/transfers-XXXXXXXX")
make_example() {
  local key="$1" name="$2" title="$3"
  local bundle="$out/$name.app"
  local contents="$bundle/Contents" id="com.opqrapp.r6.dev.$(uuidgen).sync"
  local info="$contents/Info.plist"
  mkdir -p "$contents/MacOS" "$contents/Helpers"
  cp "$build/r6" "$contents/MacOS/"
  cp "$build/r6-sync-server" "$build/r6-test-fixture" "$contents/Helpers/"
  copy_desktop_resources "$contents/Resources" dev
  cp apps/desktop/Info.plist "$info"
  plutil -replace CFBundleIdentifier -string "$id" "$info"
  plutil -replace CFBundleName -string "$title" "$info"
  plutil -replace CFBundleDisplayName -string "$title" "$info"
  plutil -insert R6TransferScenario -string "$key" "$info"
  for field in CFBundleDocumentTypes UTExportedTypeDeclarations CFBundleURLTypes; do
    plutil -remove "$field" "$info"
  done
  codesign --force --sign - "$contents/Helpers/r6-sync-server" "$contents/Helpers/r6-test-fixture"
  codesign --force --sign - "$bundle"
  codesign --verify --strict --deep "$bundle"
  "$contents/MacOS/r6" --prepare
  echo "$bundle"
}
make_example personal "01 Personal to Team" "개인에서 팀으로"
make_example team "02 Team to Personal" "팀에서 개인으로"
make_example organizations "03 Team to Team" "다른 팀으로"
make_example approval "04 Approval" "멤버와 관리자"
make_example shared "05 Shared" "외부 공유 차단"
make_example sameTeam "06 Same Team" "같은 팀 안에서"
