# Shared only by the WorktreeDev launchers. The normal desktop target has
# neither the local account fixture nor the demo entry points.
source ./script/desktop_resources.sh

build_demo() {
  local mode="$1" build="$2"
  mkdir -p "$build"
  apps/desktop/BloodUI/build.sh --demo "$build/r6"
  (
    cd apps/server
    if [[ "$mode" == requests ]]; then
      go build -overlay=../../Tests/WorktreeDev/Collaboration/agents-overlay.json -o "$build/r6-sync-server" .
    else
      go build -o "$build/r6-sync-server" .
    fi
    go build -o "$build/r6-test-fixture" ./cmd/r6-test-fixture
  )
}

package_demo() {
  local build="$1" bundle="$2" id="$3" title="$4" mode="$5"
  local contents="$bundle/Contents" info="$bundle/Contents/Info.plist"
  mkdir -p "$contents/MacOS" "$contents/Helpers"
  cp "$build/r6" "$contents/MacOS/"
  cp "$build/r6-sync-server" "$build/r6-test-fixture" "$contents/Helpers/"
  copy_desktop_resources "$contents/Resources" dev
  cp apps/desktop/Info.plist "$info"
  plutil -replace CFBundleIdentifier -string "$id" "$info"
  plutil -replace CFBundleName -string "$title" "$info"
  plutil -replace CFBundleDisplayName -string "$title" "$info"
  plutil -insert R6BloodDemo -string "$mode" "$info"
  plutil -remove CFBundleDocumentTypes "$info"
  plutil -remove UTExportedTypeDeclarations "$info"
  if [[ "$mode" == transfer ]]; then
    plutil -insert R6TransferScenario -string "$6" "$info"
    plutil -remove CFBundleURLTypes "$info"
  else
    local scheme
    scheme="r6-$(echo "$id" | tr '[:upper:]' '[:lower:]')"
    plutil -replace CFBundleURLTypes.0.CFBundleURLSchemes -json "[\"$scheme\"]" "$info"
  fi
  codesign --force --sign - "$contents/Helpers/r6-sync-server" "$contents/Helpers/r6-test-fixture"
  codesign --force --sign - "$bundle"
  codesign --verify --strict --deep "$bundle"
}
