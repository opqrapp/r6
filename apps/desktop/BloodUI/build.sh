#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
ui=apps/desktop/BloodUI
case "${1:-}" in ""|--test|--release) ;; *) echo "지원하지 않는 빌드 옵션 $1" >&2; exit 2 ;; esac
mode=${1:-dev}
out=".build/desktop-blood/${mode#--}"
export PATH="$PATH:$HOME/.blood/bin"
"$ui/core.sh" "${1:-}"
(cd "$ui"; blood pkg fetch --frozen)
renderer=$(awk '/name: "ui"/ { ui=1 } ui && /hash:/ { split($0,a,":"); gsub(/"/,"",a[3]); print a[3]; exit }' "$ui/package.lock")
[[ "$renderer" =~ ^[0-9a-f]{64}$ ]]
mac="$ui/.blood/pkgs/$renderer/mac"
flags=(-mmacosx-version-min=15.0 -arch arm64 -fobjc-arc -std=c23 -O2 -I"$mac" -I"$out")
objects=()
extra=(-D R6_BLOOD_DESKTOP)
optimization=(-Onone)
if [[ ${1:-} == --test ]]; then
    extra=(-D R6_BLOOD_DESKTOP -D R6_BLOOD_TESTS)
    files=("$ui/Native/Measure.m" "$ui"/Tests/*.m)
    # Keep the standalone test process and its working directory isolated
    # from the development app, bundled resources and local workspace.
    test_dir=$(mktemp -d "${TMPDIR:-/tmp}/r6-blood-tests.XXXXXXXX")
    trap 'rm -f "$test_dir/service-tests"; rmdir "$test_dir"' EXIT
    binary="$test_dir/service-tests"
else
    files=("$ui"/Native/*.m "$ui"/Metal/*.m)
    objects+=("$out/renderer.o")
    binary=.build/r6
    if [[ ${1:-} == --release ]]; then
        binary=${2:?missing release executable path}
        xcrun clang "${flags[@]}" -include "$ui/Metal/HGFontSmoothing.h" -c "$mac/metal_mac.m" -o "$out/renderer.o"
        extra+=(-D R6_RELEASE -F .build/sparkle -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
        flags+=(-DR6_RELEASE)
        optimization=(-O -whole-module-optimization -num-threads 8)
    fi
fi
for source in "${files[@]}"; do
    object="$out/$(basename "$source" .m).o"
    if [[ -n ${1:-} ]]; then
        xcrun clang "${flags[@]}" -Wall -Werror -Wextra -c "$source" -o "$object"
    fi
    objects+=("$object")
done
source ./script/swift_sources.sh
source "$ui/Services/build.sh"
desktop_service_sources
build_swift_highlight
if [[ ${1:-} == --test ]]; then sources+=("$ui"/Tests/*.swift); fi
if [[ ${1:-} == --release ]]; then sources+=(apps/desktop/Sources/Updates/*.swift); fi
if [[ -z ${1:-} ]]; then
    # Clang tracks included project headers. Invalidate for SDK, flags or renderer changes.
    {
        xcrun clang --version
        (cd -P "$(xcrun --show-sdk-path)" && pwd)
        printf '%s\n' "${flags[@]}"
    } > "$out/clang.next"
    if cmp -s "$out/clang.next" "$out/clang.config"; then
        rm "$out/clang.next"
    else
        mv "$out/clang.next" "$out/clang.config"
    fi
    xcrun make -s -f "$ui/Native.mk" -j8 ui="$ui" mac="$mac" out="$out" flags="${flags[*]}" objects="${objects[*]}"

    mkdir -p "$out/swift"
    /usr/bin/jq -n --args '
        $ARGS.positional | group_by(split("/") | last | ascii_downcase)[] |
        select(length > 1) | error("Swift 파일 이름이 중복됩니다: " + join(", "))
    ' "${sources[@]}"
    /usr/bin/jq -n --arg dir "$out/swift" --args '
        reduce $ARGS.positional[] as $file ({"":{"swift-dependencies":($dir+"/R6.swiftdeps")}};
            ($dir+"/"+($file | split("/") | last)) as $base |
            .[$file]={"object":($base+".o"),"swift-dependencies":($base+".swiftdeps")})
    ' "${sources[@]}" > "$out/swift/map.json"
    optimization+=(-incremental -output-file-map "$out/swift/map.json")
fi
xcrun swiftc "${optimization[@]}" -j 8 -swift-version 6 -parse-as-library -module-name R6 -target arm64-apple-macos15.0 \
  "${extra[@]}" "${highlight_flags[@]}" -import-objc-header "$out/outline.h" "${sources[@]}" \
  "${objects[@]}" "$out/liboutline.a" -framework Metal -framework Quartz -framework QuartzCore -framework CoreText \
  -framework CoreVideo -framework IOSurface -framework ImageIO -framework UniformTypeIdentifiers \
  -Xlinker -dead_strip -o "$binary"
if [[ ${1:-} == --test ]]; then (cd "$test_dir" && ./service-tests); fi
