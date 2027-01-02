#!/usr/bin/env bash
set -euo pipefail
cd -P "$(dirname "$0")/.."
usage() {
  echo "usage: $0 [--channel dev] [--with-sync] [--update-preview] [run|--build|--debug|--logs|--telemetry]" >&2
  echo "       $0 [--channel dev] [--with-sync] --verify" >&2
  echo "       $0 --stop" >&2
  exit 2
}

channel=
mode=
with_sync=false
update_preview=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --channel)
      if [[ ${2:-} == beta || ${2:-} == prod ]]; then
        echo "로컬 빌드는 dev 전용입니다. 베타와 정식 앱은 GitHub Releases에서 설치하세요." >&2
        exit 2
      fi
      [[ -z "$channel" && ${2:-} == dev ]] || usage
      channel="$2"
      shift ;;
    --with-sync)
      [[ $with_sync == false ]] || usage
      with_sync=true ;;
    --update-preview)
      [[ $update_preview == false ]] || usage
      update_preview=true ;;
    run|--build|--verify|--debug|--logs|--telemetry|--stop)
      [[ -z "$mode" ]] || usage
      mode="$1" ;;
    *) usage ;;
  esac
  shift
done
if [[ $update_preview == true && ( $mode == --verify || $mode == --stop ) ]]; then usage; fi
source ./script/dev_worktree.sh
if [[ $with_sync == true || $mode == --stop ]]; then
  if [[ $linked_dev == false && $mode != --verify ]]; then
    echo "로컬 앱에서 --with-sync와 --stop은 추가 워크트리에서만 사용할 수 있습니다." >&2
    exit 2
  fi
  [[ $mode != --stop || $with_sync == false ]] || usage
fi

source ./script/stop_app.sh

name="dotbeam Dev"
identifier="com.opqrapp.r6.dev"
bundle="$PWD/dist/dev/$name.app"
sync_bundle="$PWD/dist/dev-sync/$name Sync.app"
if [[ $mode == --stop ]]; then
  stop_app "$bundle"
  stop_app "$sync_bundle"
  stop_app "$PWD/dist/demo/dotbeam Collaboration Demo.app"
  stop_app "$PWD/dist/demo/dotbeam Requests Demo.app"
  if [[ -f "$dev_git_dir/r6-requests-id" ]]; then
    printf '보존한 할당 데모 데이터 위치\n%s\n' "$HOME/Library/Application Support/$identifier.$(worktree_dev_id requests).sync"
  fi
  if [[ -f "$dev_git_dir/r6-demo-id" ]]; then
    printf '보존한 데모 데이터 위치\n%s\n' "$HOME/Library/Application Support/$identifier.$(worktree_dev_id demo).sync"
  fi
  if [[ -f "$dev_git_dir/r6-dev-id" ]]; then
    directory="$HOME/Library/Application Support/$identifier.$(worktree_dev_id)"
    printf '보존한 데이터 위치\n%s\n%s\n' "$directory" "$directory.sync"
  fi
  exit 0
fi
profile_id=
if [[ $mode == --verify ]]; then
  profile_id=$(uuidgen)
elif [[ $linked_dev == true ]]; then
  profile_id=$(worktree_dev_id)
fi
if [[ -n $profile_id ]]; then
  identifier="$identifier.$profile_id"
  if [[ $with_sync == true ]]; then
    identifier="$identifier.sync"
    bundle="$sync_bundle"
    name="$name Sync"
  fi
  name="$name · ${PWD##*/}"
fi
if [[ $mode == --verify ]]; then
  # Leave the host's app and its running helper untouched.
  mkdir -p .build
  stage=$(mktemp -d "$PWD/.build/verify.XXXXXXXX")
  trap 'find "$stage" -depth -delete' EXIT
  bundle="$stage/Dev.app"
else
  stop_app "$bundle"
fi
binary="$bundle/Contents/MacOS/r6"
source ./script/desktop_resources.sh
./apps/desktop/BloodUI/build.sh

mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
copy_desktop_resources "$bundle/Contents/Resources" dev
info="$bundle/Contents/Info.plist"
cp apps/desktop/Info.plist "$info"
plutil -replace CFBundleIdentifier -string "$identifier" "$info"
set_desktop_name "$bundle/Contents" "$name"
if [[ $update_preview == true ]]; then
  plutil -insert R6TestBetaUpdates -bool true "$info"
fi
if [[ $mode == --verify ]]; then
  # A disposable app must not register as a document or URL handler.
  for key in CFBundleDocumentTypes UTExportedTypeDeclarations CFBundleURLTypes; do
    plutil -remove "$key" "$info"
  done
else
  scheme=r6-dev
  if [[ -n $profile_id ]]; then
    plutil -insert R6DevFeedback -bool true "$info"
    scheme="r6-$(echo "$identifier" | tr '[:upper:]' '[:lower:]')"
  fi
  plutil -replace CFBundleURLTypes.0.CFBundleURLSchemes -json "[\"$scheme\"]" "$info"
  for type in 0 1 2; do
    plutil -replace "CFBundleDocumentTypes.$type.LSHandlerRank" -string Alternate "$info"
  done
fi
cp .build/r6 "$binary"
if [[ -n $profile_id ]]; then
  helper="$bundle/Contents/Helpers/r6-sync-server"
  mkdir -p "$bundle/Contents/Helpers"
  flags=
  if [[ $linked_dev == true && $with_sync == true && $mode != --verify ]]; then
    flags=$(sync_invitation_flags "$scheme")
  fi
  (cd apps/server && go build -o "$helper" -ldflags "$flags" .)
  codesign --force --sign - "$helper"
fi
codesign --force --sign - "$bundle"
# The reused bundle must advertise changes to its icon to Launch Services.
touch "$bundle"
case "$mode" in
  --build) exit ;;
  --verify) ./script/ui-native app "$bundle"; exit ;;
  --debug) exec lldb -- "$binary" ;;
esac
/usr/bin/open -n "$bundle"
case "$mode" in
  --logs) /usr/bin/log stream --info --style compact --predicate "processImagePath == \"$binary\"" ;;
  --telemetry) /usr/bin/log stream --info --style compact --predicate "subsystem == \"$identifier\"" ;;
esac
