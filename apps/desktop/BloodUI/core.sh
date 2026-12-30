#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out="$PWD/.build/desktop-blood"
src="$PWD/apps/desktop/BloodUI"
mkdir -p "$out"
stage=$(mktemp -d "$out/outline.XXXXXXXX")
trap 'find "$stage" -depth -delete' EXIT
cp packages/outline/*.blood "$stage/"
cp "$src"/{Core,Scene,Shell,Editor,Components}/*.blood "$stage/"
cp "$src/Tests/fixtures.blood" "$stage/"
export PATH="$PATH:$HOME/.blood/bin"
if [[ ${1:-} == --test ]]; then
    cp "$src"/Tests/*.blood "$src/Native/Measure.m" "$stage/"
    # Compare with the actual Foundation-only layout used by the original desktop.
    xcrun swiftc -swift-version 6 "$src"/../Sources/Workspace/Panes/Layout/*.swift \
        "$src/Tests/PaneParity/main.swift" -o "$stage/pane-reference"
    "$stage/pane-reference" > "$stage/desktop_pane_cases.blood"
    cp "$src/Tests/PaneParity/layout.blood" "$stage/desktop_pane_tests.blood"
    source ./script/swift_sources.sh
    source "$src/Services/build.sh"
    desktop_syntax_sources
    build_swift_highlight
    # Exercise the production tokenizer from the standalone Blood test runner.
    xcrun swiftc -target arm64-apple-macos15.0 -swift-version 6 -parse-as-library -emit-library \
        "${highlight_flags[@]}" "${syntax_sources[@]}" "$src/Services/SyntaxBridge.swift" \
        -Xlinker -install_name -Xlinker "$stage/libDesktopSyntax.dylib" -o "$stage/libDesktopSyntax.dylib"
    export SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
    # Blood invokes clang by name for Measure.m. Use the compiler matching
    # the macOS SDK even when another toolchain supplies clang on PATH.
    (cd "$stage"; PATH="$(dirname "$(xcrun --find clang)"):$PATH" blood test --release)
    cp "$src/Core/package.blood" "$stage/"
fi
cd "$stage"
blood check
blood lint
if [[ ${1:-} == --check ]]; then exit; fi
blood build outline --release --target macos-arm64 --emit staticlib \
  --emit-header "$out/outline.h" -o "$out/liboutline.a"
