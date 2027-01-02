#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build
fixture=$(mktemp -d "$PWD/.build/작업 폴더 [dev].XXXXXXXX")
trap 'find "$fixture" -depth -delete' EXIT
mkdir -p "$fixture"/{script,bin,apps/desktop,apps/server}
cp script/stop_app.m script/{build_and_run,dev_worktree,server,stop_app,desktop_resources}.sh "$fixture/script/"
cp apps/desktop/Info.plist "$fixture/apps/desktop/"
cp -R apps/desktop/Resources "$fixture/apps/desktop/"
mkdir -p "$fixture/packages/desktop-ui"
cp -R packages/desktop-ui/Resources "$fixture/packages/desktop-ui/"
mkdir -p "$fixture/apps/desktop/Vendor"
cp -R apps/desktop/Vendor/{SyntaxGrammars,NanumSquareNeo} "$fixture/apps/desktop/Vendor/"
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
for key in CFBundleDocumentTypes UTExportedTypeDeclarations CFBundleURLTypes R6DevFeedback; do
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
    else
      [[ $1 == clang && $5 == script/stop_app.m && $6 == -o ]]
      cat > "$7" <<'STOP'
#!/bin/bash
set -euo pipefail
[[ -f "$1/active" ]]
echo "$1" >> terminated
unlink "$1/active"
STOP
      chmod +x "$7"
    fi ;;
  go)
    [[ $1 == build && $2 == -o && $4 == -ldflags && $6 == . ]]
    if [[ $3 == */dev-sync/*.app/Contents/Helpers/r6-sync-server ]]; then
      scheme=$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw "${3%/Helpers/*}/Info.plist")
      [[ $scheme == r6-com.opqrapp.r6.dev.*.sync ]]
      [[ $5 == "-X main.developmentScheme=$scheme -X 'main.developmentFnox=${PWD%/apps/server}/bin/fnox'" ]]
    else
      [[ -z $5 ]]
    fi
    touch "$3" ;;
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
  [[ $(value "$1" CFBundleName) == "닷빔" ]]
  [[ $(value "$1" CFBundleDisplayName) == "$2" ]]
  [[ $(plutil -extract R6ProductName raw "$strings") == dotbeam ]]
  [[ $(plutil -extract CFBundleDisplayName raw "$strings") == "$2" ]]
  if plutil -extract CFBundleName xml1 -o - "$strings" >/dev/null 2>&1; then return 1; fi
}

check_dev_icon() {
  local resources="$1/Contents/Resources"
  test "$(value "$1" CFBundleIconFile)" = AppIcon.icns
  test "$(find "$resources" -name 'AppIcon*.icns')" = "$resources/AppIcon.icns"
  cmp apps/desktop/Resources/Brand/AppIconDev.icns "$resources/AppIcon.icns"
  for font in packages/desktop-ui/Resources/Inter/*.ttf; do
    cmp "$font" "$resources/Fonts/${font##*/}"
  done
  cmp packages/desktop-ui/Resources/UI3.md "$resources/UI3.md"
}

source ./script/desktop_resources.sh
expect_rejection copy_desktop_resources rejected invalid
test ! -e rejected

build=./script/build_and_run.sh
dev="$PWD/dist/dev/dotbeam Dev.app"
sync="$PWD/dist/dev-sync/dotbeam Dev Sync.app"
expect_rejection "$build" --build --with-sync
expect_rejection "$build" --stop
expect_rejection "$build" --update-preview --update-preview --build
expect_rejection "$build" --update-preview --verify
expect_rejection "$build" --update-preview --stop
mkdir -p "$dev/Contents/Resources"
cp apps/desktop/Resources/Brand/AppIcon.icns "$dev/Contents/Resources/"
touch "$dev/Contents/Resources/Logo.png" "$dev/Contents/Resources/Prism.js" "$dev/Contents/Resources/Prism-LICENSE.txt"
"$build" --build
[[ $(value "$dev" CFBundleIdentifier) == com.opqrapp.r6.dev ]]
check_app_names "$dev" "dotbeam Dev"
check_dev_icon "$dev"
[[ ! -e "$dev/Contents/Resources/Logo.png" ]]
[[ $(value "$dev" CFBundleURLTypes.0.CFBundleURLSchemes) == 1 ]]
[[ $(value "$dev" CFBundleURLTypes.0.CFBundleURLSchemes.0) == r6-dev ]]
for type in 0 1 2; do
  [[ $(value "$dev" "CFBundleDocumentTypes.$type.LSHandlerRank") == Alternate ]]
done
cmp apps/desktop/Vendor/SyntaxGrammars/LICENSE "$dev/Contents/Resources/SyntaxGrammars-LICENSE.txt"
[[ $(value "$dev" ATSApplicationFontsPath) == Fonts/ ]]
for font in apps/desktop/Vendor/NanumSquareNeo/*.otf; do
  cmp "$font" "$dev/Contents/Resources/Fonts/${font##*/}"
done
cmp apps/desktop/Vendor/NanumSquareNeo/LICENSE "$dev/Contents/Resources/NanumSquareNeo-LICENSE.txt"
[[ ! -e "$dev/Contents/Resources/Prism.js" && ! -e "$dev/Contents/Resources/Prism-LICENSE.txt" ]]
[[ ! -e repository/r6-dev-id ]]

"$build" --update-preview --build
[[ $(value "$dev" R6TestBetaUpdates) == true ]]
"$build" --channel dev --build
if value "$dev" R6TestBetaUpdates >/dev/null 2>&1; then exit 1; fi
[[ ! -e "$dev/Contents/Resources/SwiftHighlight-LICENSE.txt" ]]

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
check_app_names "$dev" "dotbeam Dev · ${PWD##*/}"
check_app_names "$sync" "dotbeam Dev Sync · ${PWD##*/}"
[[ $(tail -n 2 signed) == "$sync/Contents/Helpers/r6-sync-server"$'\n'"$sync" ]]
for bundle in "$dev" "$sync"; do
  check_dev_icon "$bundle"
  [[ $(value "$bundle" R6DevFeedback) == true ]]
  [[ $(value "$bundle" CFBundleURLTypes.0.CFBundleURLSchemes) == 1 ]]
  [[ $(value "$bundle" CFBundleURLTypes.0.CFBundleURLSchemes.0) != r6-dev ]]
  for type in 0 1 2; do
    [[ $(value "$bundle" "CFBundleDocumentTypes.$type.LSHandlerRank") == Alternate ]]
  done
done

# Launch Services can decompose Hangul in both the checkout and the app name.
cat > bin/ps <<'EOF'
#!/bin/bash
echo "  41 $PWD/other/dist/dev/dotbeam Dev.app/Contents/MacOS/r6"
for app in dist/*/*.app; do
  [[ -f "$app/active" ]] || continue
  echo "  42 $PWD/$app/Contents/MacOS/r6" | iconv -f UTF-8 -t UTF-8-MAC
  echo "  43 $PWD/$app/Contents/Helpers/r6-sync-server" | iconv -f UTF-8 -t UTF-8-MAC
done
EOF
chmod +x bin/ps
demo="dist/demo/dotbeam Collaboration Demo.app"
legacy="$PWD/dist/dev/r6 Dev.app"
spacer="$PWD/dist/dev/Spacer Dev.app"
previous="$PWD/dist/dev/PadoPado Dev.app"
korean="$PWD/dist/dev/파도파도 Dev.app"
mkdir -p "$demo" "$spacer" "$previous" "$legacy" "$korean"
source ./script/dev_worktree.sh
demo_id="com.opqrapp.r6.dev.$(worktree_dev_id demo).sync"
[[ "$demo_id" != "$id.sync" && "$demo_id" == "com.opqrapp.r6.dev.$(worktree_dev_id demo).sync" ]]
touch "$dev/active" "$spacer/active" "$previous/active" "$korean/active" "$legacy/active" "$sync/active" "$demo/active"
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
[[ $(cat terminated) == "$dev"$'\n'"$spacer"$'\n'"$previous"$'\n'"$korean"$'\n'"$legacy"$'\n'"$sync"$'\n'"$demo" ]]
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
