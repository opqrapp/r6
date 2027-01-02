#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
ui=apps/desktop/BloodUI
case "${1:-}" in ""|--test|--release|--checks|--audit|--demo) ;; *) echo "지원하지 않는 빌드 옵션 $1" >&2; exit 2 ;; esac
mode=${1:-dev}
out=".build/desktop-blood/${mode#--}"
export PATH="$PATH:$HOME/.blood/bin"
"$ui/core.sh" "${1:-}"
source "$ui/renderer.sh"
renderer=$(ui_package_path ui)
digest=${renderer##*/}
[[ "$digest" =~ ^[0-9a-f]{64}$ && -s "$renderer/mac/metal_mac.m" ]]
# Keep the Makefile inputs relative even when the package cache contains spaces.
mac="$out/ui-$digest"
ln -sfn "$renderer/mac" "$mac"
flags=(-mmacosx-version-min=15.0 -arch arm64 -fobjc-arc -std=c23 -O2 -DR6_DESKTOP_BACKEND -I"$ui/Native" -I"$(xcrun --show-sdk-path)/usr/include/libxml2" -I"$mac" -I"$out")
objects=()
extra=()
if [[ ${1:-} == --test ]]; then
    flags+=(-DR6_BLOOD_TESTS)
    files=("$ui"/Native/{Measure,ShortcutStorage,FindText,DocumentImages,Updates,ChannelStorage,AccountStorage,LoginListener}.m
           "$ui"/Native/{FormattedPaste,MarkdownPaste,MarkdownCode,HTMLPaste,PasteboardText}.m
           "$ui"/Native/{PasteLinks,PasteLinkScanner,PasteParagraphs}.m
           "$ui"/Native/{LocalLinksStore,LocalLinks,SessionSheets,TextScrollHost,Profiler,ProfilerStore,LiveFrames}.m
           "$ui"/Tests/*.m)
    # Keep the standalone test process and its working directory isolated
    # from the development app, bundled resources and local workspace.
    test_dir=$(mktemp -d "${TMPDIR:-/tmp}/r6-blood-tests.XXXXXXXX")
    trap 'rm -f "$test_dir/service-tests"; rmdir "$test_dir"' EXIT
    binary="$test_dir/service-tests"
else
    files=("$ui"/Native/*.m "$ui"/Metal/*.m)
    stage_observed_renderer "$mac/metal_mac.m" "$out/HGMetalObserved.inc"
    objects+=("$out/renderer.o")
    binary=.build/r6
    if [[ $mode != dev ]]; then
        xcrun clang "${flags[@]}" -c "$ui/Metal/Renderer/HGRenderer.m" -o "$out/renderer.o"
    fi
    if [[ $mode == dev ]]; then
        flags+=(-DR6_DEV_UPDATE_PREVIEW)
    elif [[ $mode == --demo ]]; then
        binary=${2:?missing demo executable path}
        flags+=(-DR6_BLOOD_DEMO)
        files+=(Tests/WorktreeDev/Demo*.m)
    elif [[ $mode == --checks || $mode == --audit ]]; then
        binary=.build/checks
        if [[ $mode == --audit ]]; then binary=.build/editing-audit; fi
        flags+=(-DR6_NATIVE_CHECKS)
        files+=("$ui"/Tests/Native/*.m)
    elif [[ $mode == --release ]]; then
        binary=${2:?missing release executable path}
        flags+=(-DR6_RELEASE -F.build/sparkle)
        extra+=(-F.build/sparkle -framework Sparkle -Wl,-rpath,@executable_path/../Frameworks)
    fi
fi
files+=("$ui"/Native/Backend/*.m)
if [[ $mode == --test || $mode == --checks || $mode == --audit ]]; then
    files+=("$ui"/Tests/Driver/*.m)
fi
for source in "${files[@]}"; do
    object="$out/$(basename "$source" .m).o"
    if [[ -n ${1:-} ]]; then
        xcrun clang "${flags[@]}" -Wall -Werror -Wextra -c "$source" -o "$object"
    fi
    objects+=("$object")
done
if [[ -z ${1:-} ]]; then
    # Clang tracks included project headers. Invalidate for SDK, flags or renderer changes.
    {
        xcrun clang --version
        (cd -P "$(xcrun --show-sdk-path)" && pwd)
        printf '%s\n' "$renderer" "${flags[@]}"
    } > "$out/clang.next"
    if cmp -s "$out/clang.next" "$out/clang.config"; then
        rm "$out/clang.next"
    else
        # Clang dependency files can still refer to a retired package cache.
        rm -f "$out"/*.d
        mv "$out/clang.next" "$out/clang.config"
    fi
    xcrun make -s -f "$ui/Native.mk" -j8 ui="$ui" mac="$mac" out="$out" flags="${flags[*]}" objects="${objects[*]}"

fi
xcrun clang "${flags[@]}" ${extra[@]+"${extra[@]}"} -framework AppKit -framework Carbon -framework Foundation \
  "${objects[@]}" "$out/liboutline.a" -lsqlite3 -lxml2 -framework Network -framework Security -framework Metal -framework Quartz -framework QuartzCore -framework CoreText \
  -framework CoreVideo -framework IOSurface -framework ImageIO -framework UniformTypeIdentifiers \
  -Xlinker -dead_strip -o "$binary"
if [[ ${1:-} == --test ]]; then (cd "$test_dir" && ./service-tests); fi
