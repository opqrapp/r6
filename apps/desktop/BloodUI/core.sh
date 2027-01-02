#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
case "${1:-}" in ""|--test|--release|--check|--checks|--audit|--demo) ;; *) echo "지원하지 않는 빌드 옵션 $1" >&2; exit 2 ;; esac
mode=${1:-dev}
out="$PWD/.build/desktop-blood/${mode#--}"
src="$PWD/apps/desktop/BloodUI"
mkdir -p "$out"
stage=$(mktemp -d "$out/outline.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
source "$src/sources.sh"
desktop_sources "$src"
if [[ $mode == --demo ]]; then sources+=(Tests/WorktreeDev/{Demo*,Transfers/demo}.blood); fi
if [[ $mode == --test || $mode == --checks || $mode == --audit ]]; then
    sources+=("$src"/Tests/Driver/*.blood)
fi
export PATH="$PATH:$HOME/.blood/bin"
stage_desktop_workspace "$src" "$stage"
cd "$stage/outline"
if [[ -z ${1:-} ]]; then
    # Only a successful dev build with exactly the same staged inputs is reusable.
    key=$({
        blood --version
        (cd -P "$(xcrun --show-sdk-path)" && pwd)
        xcrun clang --version
        shasum -a 256 "$src"/{core,sources,renderer}.sh "$src/../../../packages/desktop-ui/package.lock" ./*.blood ../workspace.blood
        find ../kit -name '*.blood' -type f -exec shasum -a 256 {} + | LC_ALL=C sort
    } | shasum -a 256)
    if [[ -s "$out/liboutline.a" && -s "$out/outline.h" && -f "$out/core.key" &&
          "$(<"$out/core.key")" == "$key" ]]; then exit 0; fi
fi
blood check
blood lint outline
if [[ ${1:-} == --check ]]; then exit; fi
blood build outline --release --target macos-arm64 --emit staticlib \
  --emit-header outline.h -o liboutline.a
# Preserve the header timestamp if the C ABI did not change.
rm -f "$out/core.key"
if ! cmp -s outline.h "$out/outline.h"; then mv outline.h "$out/"; fi
mv liboutline.a "$out/"
if [[ -z ${1:-} ]]; then printf '%s\n' "$key" > "$out/core.key"; fi
if [[ $mode == --test ]]; then
    cp "$src"/Tests/{*.blood,PaneParity/*.blood,Integration/*.blood,Integration/*.m,Driver/WorktreeFixture.m} .
    cp "$src"/Native/{Measure,ShortcutStorage,FindText,DocumentImages,Updates,ChannelStorage,LoginListener,AccountStorage}.m .
    cp "$src"/Native/Backend/*.m "$src"/Native/{CaptionFaces,Services,ProfilerCounters,Diagnostics,StoreCodes,StoreArguments,R6Pages,PageSync,PageIndex,PageCodec}.h "$out/outline.h" .
    stage_desktop_manifest "$src/Tests/package.blood" .
    export SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
    export R6_TEST_BIN_DIR="$(dirname "$(dirname "$out")")"
    shift
    # These integration cases each send a quarter-million rows to a real
    # server. Leave the default deadline in place for ordinary tests.
    if [[ $# == 0 ]]; then
        while IFS= read -r name; do
            set -- "$@" "--timeout=outline.$name=120"
        done < <(awk -F'"' '/^test "bulk queue / { print $2 }' sync_bulk*.blood)
    fi
    PATH="$(dirname "$(xcrun --find clang)"):$PATH" blood test outline --release "$@"
fi
