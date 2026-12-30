#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source ./script/desktop_resources.sh

# Run checks in real bundles with disposable Application Support and defaults.
home=$(mktemp -d "$PWD/.build/profile.XXXXXXXX")
trap 'find "$home" -depth -delete' EXIT
id="com.opqrapp.r6.dev.$(uuidgen)"
for mode in local sync; do
  if [[ $mode == sync && " $* " != *" --sync "* ]]; then break; fi
  contents="$home/$mode.app/Contents"
  mkdir -p "$contents/MacOS"
  copy_desktop_resources "$contents/Resources" dev
  cp .build/checks "$contents/MacOS/r6"
  mkdir -p "$contents/Helpers"
  cp .build/r6-sync-server "$contents/Helpers/"
  if [[ $mode == sync ]]; then
    id="$id.sync"
  fi
  cp apps/desktop/Info.plist "$contents/Info.plist"
  plutil -replace CFBundleIdentifier -string "$id" "$contents/Info.plist"
  plutil -replace CFBundleName -string "스페이서 Test · $mode" "$contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "스페이서 Test · $mode" "$contents/Info.plist"
  # A temporary test bundle must not become a Finder or document-link handler.
  for key in CFBundleDocumentTypes UTExportedTypeDeclarations CFBundleURLTypes; do
    plutil -remove "$key" "$contents/Info.plist"
  done
  CFFIXED_USER_HOME="$home" "$contents/MacOS/r6" --check-worktree "$@" "$mode"
  if [[ $mode == local ]]; then
    # The fixture CLI only accepts test accounts. Create the local account after all seeding.
    CFFIXED_USER_HOME="$home" "$contents/MacOS/r6" --check-worktree --local-login "$mode"
  fi
  CFFIXED_USER_HOME="$home" "$contents/MacOS/r6" --check-worktree --restart "$mode"
done
