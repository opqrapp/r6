#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build
fixture=$(mktemp -d "$PWD/.build/작업 폴더 [dev].XXXXXXXX")
trap 'find "$fixture" -depth -delete' EXIT
mkdir -p "$fixture"/{script,bin,apps/desktop,apps/server}
cp script/{build_and_run,dev_worktree,server,stop_app,swift_sources}.sh "$fixture/script/"
cp apps/desktop/Info.plist "$fixture/apps/desktop/"
cp -R apps/desktop/Resources "$fixture/apps/desktop/"
mkdir -p "$fixture/apps/desktop/Sources/Auth"
cp apps/desktop/Sources/Auth/GoogleSignIn.png "$fixture/apps/desktop/Sources/Auth/"
mkdir -p "$fixture/apps/desktop/Vendor"
cp -R apps/desktop/Vendor/{SwiftHighlight,NanumSquareNeo} "$fixture/apps/desktop/Vendor/"
cd "$fixture"

# Use real Git directory resolution without registering any worktree in the checkout.
export GIT_COMMON_DIR="$PWD/repository" GIT_DIR="$PWD/repository"
mkdir -p repository/{objects,refs} first second
for dir in repository first second; do
  printf 'ref: refs/heads/main\n' > "$dir/HEAD"
done

# Exercise packaging without starting an app, building the products or reading credentials.
export PATH="$PWD/bin:$PATH"
mkdir -p apps/desktop/BloodUI
cat > apps/desktop/BloodUI/build.sh <<'STUB'
#!/bin/bash
set -euo pipefail
echo build >> verify-order
mkdir -p .build
touch .build/r6
STUB
# A regression in --verify must fail the fixture without asking Launch Services to open an app.
sed -i '' 's|/usr/bin/open |./bin/unexpected-open |g' script/build_and_run.sh
printf '#!/bin/bash\necho open >> verify-order\nexit 1\n' > bin/unexpected-open
cat > script/ui-native <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ $# == 2 && $1 == app && $2 == "$PWD/.build/verify."*/Dev.app ]]
echo "$1" >> verify-order
[[ -f "$2/Contents/MacOS/r6" && -f "$2/Contents/Helpers/r6-sync-server" ]]
[[ $(tail -2 signed) == "$2/Contents/Helpers/r6-sync-server"$'\n'"$2" ]]
info="$2/Contents/Info.plist"
for key in CFBundleDocumentTypes UTExportedTypeDeclarations CFBundleURLTypes; do
  if plutil -extract "$key" xml1 -o - "$info" >/dev/null 2>&1; then exit 1; fi
done
plutil -extract CFBundleIdentifier raw "$info" > verify-id
echo "$2" > verify-bundle
if [[ ${FAIL_VERIFY:-} == true ]]; then exit 17; fi
EOF
chmod +x script/ui-native bin/unexpected-open
cat > bin/tool <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "${0##*/}" in
  xcrun)
    if [[ $1 == --show-sdk-path ]]; then
      echo "$PWD"
    elif [[ $1 == swiftc && $2 == -print-target-info ]]; then
      echo swift6
    elif [[ $1 == swiftc && $2 == -O ]]; then
      [[ " $* " == *" -module-name SwiftHighlight -emit-library -static "* ]]
      echo build >> highlights
      while [[ $1 != -emit-module-path ]]; do shift; done
      echo module > "$2"
      [[ $3 == -o ]]
      echo library > "$4"
      if [[ ${PUBLISH_FIRST:-} == true ]]; then
        echo concurrent > "$(dirname "$(dirname "$4")")/libSwiftHighlight.a"
      fi
    elif [[ $1 == swiftc ]]; then
      while [[ $1 != -I ]]; do shift; done
      [[ -s "$2/SwiftHighlight.swiftmodule" && $3 == "$2/libSwiftHighlight.a" && -s "$3" ]]
      touch .build/r6
    else
      [[ $1 == swift && $2 == -e && -f "$4/active" ]]
      echo "$4" >> terminated
      unlink "$4/active"
    fi ;;
  go) [[ $1 == build && $2 == -o ]]; touch "$3" ;;
  codesign) [[ -e $4 ]]; echo "$4" >> signed ;;
  fnox) exit 1 ;;
esac
EOF
chmod +x apps/desktop/BloodUI/build.sh bin/tool
for tool in xcrun go codesign fnox; do ln -s tool "bin/$tool"; done

expect_rejection() {
  local status=0
  "$@" 2>error || status=$?
  [[ $status == 2 && -s error ]]
}

value() {
  plutil -extract "$2" raw "$1/Contents/Info.plist"
}

check_app_names() {
  local strings="$1/Contents/Resources/en.lproj/InfoPlist.strings"
  [[ $(value "$1" CFBundleName) == "스페이서" ]]
  [[ $(value "$1" CFBundleDisplayName) == "$2" ]]
  [[ $(plutil -extract R6ProductName raw "$strings") == Spacer ]]
  [[ $(plutil -extract CFBundleDisplayName raw "$strings") == "$2" ]]
  if plutil -extract CFBundleName xml1 -o - "$strings" >/dev/null 2>&1; then return 1; fi
}

check_dev_icon() {
  local resources="$1/Contents/Resources"
  test "$(value "$1" CFBundleIconFile)" = AppIcon.icns
  test "$(find "$resources" -name 'AppIcon*.icns')" = "$resources/AppIcon.icns"
  cmp apps/desktop/Resources/Brand/AppIconDev.icns "$resources/AppIcon.icns"
}

source ./script/swift_sources.sh
expect_rejection copy_desktop_resources rejected invalid
test ! -e rejected

build=./script/build_and_run.sh
dev="$PWD/dist/dev/Spacer Dev.app"
sync="$PWD/dist/dev-sync/Spacer Dev Sync.app"
expect_rejection "$build" --build --with-sync
expect_rejection "$build" --stop
mkdir -p "$dev/Contents/Resources"
cp apps/desktop/Resources/Brand/AppIcon.icns "$dev/Contents/Resources/"
touch "$dev/Contents/Resources/Logo.png" "$dev/Contents/Resources/Prism.js" "$dev/Contents/Resources/Prism-LICENSE.txt"
"$build" --build
[[ $(value "$dev" CFBundleIdentifier) == com.opqrapp.r6.dev ]]
check_app_names "$dev" "Spacer Dev"
check_dev_icon "$dev"
[[ ! -e "$dev/Contents/Resources/Logo.png" ]]
[[ $(value "$dev" CFBundleURLTypes.0.CFBundleURLSchemes) == 1 ]]
[[ $(value "$dev" CFBundleURLTypes.0.CFBundleURLSchemes.0) == r6-dev ]]
for type in 0 1; do
  [[ $(value "$dev" "CFBundleDocumentTypes.$type.LSHandlerRank") == Alternate ]]
done
cmp apps/desktop/Vendor/SwiftHighlight/LICENSE "$dev/Contents/Resources/SwiftHighlight-LICENSE.txt"
[[ $(value "$dev" ATSApplicationFontsPath) == Fonts/ ]]
for font in apps/desktop/Vendor/NanumSquareNeo/*.otf; do
  cmp "$font" "$dev/Contents/Resources/Fonts/${font##*/}"
done
cmp apps/desktop/Vendor/NanumSquareNeo/LICENSE "$dev/Contents/Resources/NanumSquareNeo-LICENSE.txt"
[[ ! -e "$dev/Contents/Resources/Prism.js" && ! -e "$dev/Contents/Resources/Prism-LICENSE.txt" ]]
[[ ! -e repository/r6-dev-id ]]

"$build" --channel dev --build
# Check the highlight cache separately. The legacy audit still imports it.
build_swift_highlight
[[ $(wc -l < highlights) -eq 1 ]]
echo '// changed' >> apps/desktop/Vendor/SwiftHighlight/Sources/SwiftHighlight/Core/Scope.swift
PUBLISH_FIRST=true build_swift_highlight
[[ $(wc -l < highlights) -eq 2 ]]
build_swift_highlight
[[ $(cat "${highlight_flags[2]}") == concurrent ]]

for channel in beta prod; do
  expect_rejection "$build" --channel "$channel" --build
  grep -Fq 'GitHub Releases' error
  [[ ! -e "dist/$channel" ]]
done
GIT_DIR="$PWD/first"
expect_rejection ./script/server.sh dev run
expect_rejection "$build" --channel beta --build --with-sync
expect_rejection "$build" --channel prod --stop
expect_rejection "$build" --with-sync --stop
"$build" --stop
[[ ! -e first/r6-dev-id ]]
"$build" --build
id="com.opqrapp.r6.dev.$(cat first/r6-dev-id)"
[[ $(value "$dev" CFBundleIdentifier) == "$id" ]]
[[ -f "$dev/Contents/Helpers/r6-sync-server" ]]
"$build" --with-sync --build
[[ $(value "$sync" CFBundleIdentifier) == "$id.sync" ]]
[[ $(value "$sync" CFBundleURLTypes.0.CFBundleURLSchemes.0) != $(value "$dev" CFBundleURLTypes.0.CFBundleURLSchemes.0) ]]
check_app_names "$dev" "Spacer Dev · ${PWD##*/}"
check_app_names "$sync" "Spacer Dev Sync · ${PWD##*/}"
[[ $(tail -n 2 signed) == "$sync/Contents/Helpers/r6-sync-server"$'\n'"$sync" ]]
for bundle in "$dev" "$sync"; do
  check_dev_icon "$bundle"
  [[ $(value "$bundle" CFBundleURLTypes.0.CFBundleURLSchemes) == 1 ]]
  [[ $(value "$bundle" CFBundleURLTypes.0.CFBundleURLSchemes.0) != r6-dev ]]
  for type in 0 1; do
    [[ $(value "$bundle" "CFBundleDocumentTypes.$type.LSHandlerRank") == Alternate ]]
  done
done

# Launch Services can decompose Hangul in both the checkout and the app name.
cat > bin/ps <<'EOF'
#!/bin/bash
echo "  41 $PWD/other/dist/dev/Spacer Dev.app/Contents/MacOS/r6"
for app in dist/*/*.app; do
  [[ -f "$app/active" ]] || continue
  echo "  42 $PWD/$app/Contents/MacOS/r6" | iconv -f UTF-8 -t UTF-8-MAC
  echo "  43 $PWD/$app/Contents/Helpers/r6-sync-server" | iconv -f UTF-8 -t UTF-8-MAC
done
EOF
chmod +x bin/ps
demo="dist/demo/Spacer Collaboration Demo.app"
legacy="$PWD/dist/dev/r6 Dev.app"
previous="$PWD/dist/dev/PadoPado Dev.app"
korean="$PWD/dist/dev/파도파도 Dev.app"
mkdir -p "$demo" "$previous" "$legacy" "$korean"
source ./script/dev_worktree.sh
demo_id="com.opqrapp.r6.dev.$(worktree_dev_id demo).sync"
[[ "$demo_id" != "$id.sync" && "$demo_id" == "com.opqrapp.r6.dev.$(worktree_dev_id demo).sync" ]]
touch "$dev/active" "$previous/active" "$korean/active" "$legacy/active" "$sync/active" "$demo/active"
source ./script/stop_app.sh
[[ $(binary_pids "$dev/Contents/MacOS/r6") == 42 ]]
[[ $(binary_pids "$dev/Contents/Helpers/r6-sync-server") == 43 ]]

# Native verification must leave both local apps running, even on failure.
for tree in first repository; do
  : > verify-order
  GIT_DIR="$PWD/$tree" "$build" --verify
  [[ $(cat verify-order) == $'build\napp' && ! -e $(cat verify-bundle) ]]
  verify_id=$(cat verify-id)
  [[ $verify_id =~ ^com\.opqrapp\.r6\.dev\.[0-9A-F-]{36}$ && $verify_id != "$id" ]]
  : > verify-order
  GIT_DIR="$PWD/$tree" "$build" --verify --with-sync
  [[ $(cat verify-order) == $'build\napp' && ! -e $(cat verify-bundle) ]]
  sync_id=$(cat verify-id)
  [[ $sync_id =~ ^com\.opqrapp\.r6\.dev\.[0-9A-F-]{36}\.sync$ && $sync_id != "$id.sync" ]]
  [[ $sync_id != "$verify_id.sync" ]]
done
: > verify-order
status=0
FAIL_VERIFY=true "$build" --verify || status=$?
[[ $status == 17 && $(cat verify-order) == $'build\napp' && ! -e $(cat verify-bundle) ]]
[[ ! -e terminated && ! -e repository/r6-dev-id ]]
[[ $(value "$dev" CFBundleIdentifier) == "$id" && $(value "$sync" CFBundleIdentifier) == "$id.sync" ]]
"$build" --stop > stopped
[[ $(cat terminated) == "$dev"$'\n'"$previous"$'\n'"$korean"$'\n'"$legacy"$'\n'"$sync"$'\n'"$demo" ]]
grep -Fxq "$HOME/Library/Application Support/$demo_id" stopped
grep -Fxq "$HOME/Library/Application Support/$id" stopped
grep -Fxq "$HOME/Library/Application Support/$id.sync" stopped

GIT_DIR="$PWD/second"
source ./script/dev_worktree.sh
worktree_dev_id > first-id &
other=$!
worktree_dev_id > other-id
wait "$other"
cmp first-id other-id
"$build" --build
[[ $(value "$dev" CFBundleIdentifier) != "$id" ]]
echo broken > second/r6-dev-id
if "$build" --build 2>error; then exit 1; fi
grep -Fq '워크트리 식별자' error
echo '개발 워크트리별 앱과 서버 격리 검사 통과'
