#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
ui=apps/desktop/BloodUI
out=.build/desktop-blood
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
    xcrun clang "${flags[@]}" -include "$ui/Metal/HGFontSmoothing.h" -c "$mac/metal_mac.m" -o "$out/renderer.o"
    objects+=("$out/renderer.o")
    binary=.build/r6
    if [[ ${1:-} == --release ]]; then
        binary=${2:?missing release executable path}
        extra+=(-D R6_RELEASE -F .build/sparkle -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
        flags+=(-DR6_RELEASE)
        optimization=(-O -whole-module-optimization -num-threads 8)
    fi
fi
for source in "${files[@]}"; do
    object="$out/$(basename "$source" .m).o"
    xcrun clang "${flags[@]}" -Wall -Werror -Wextra -c "$source" -o "$object"
    objects+=("$object")
done
source ./script/swift_sources.sh
source "$ui/Services/build.sh"
desktop_service_sources
build_swift_highlight
if [[ ${1:-} == --test ]]; then sources+=("$ui"/Tests/*.swift); fi
if [[ ${1:-} == --release ]]; then sources+=(apps/desktop/Sources/Updates/*.swift); fi
xcrun swiftc "${optimization[@]}" -j 8 -swift-version 6 -parse-as-library -module-name R6 -target arm64-apple-macos15.0 \
  "${extra[@]}" "${highlight_flags[@]}" -import-objc-header "$out/outline.h" "${sources[@]}" \
  "${objects[@]}" "$out/liboutline.a" -framework Metal -framework Quartz -framework QuartzCore -framework CoreText \
  -framework CoreVideo -framework IOSurface -framework ImageIO -framework UniformTypeIdentifiers \
  -Xlinker -dead_strip -o "$binary"
if [[ ${1:-} == --test ]]; then (cd "$test_dir" && ./service-tests); fi
