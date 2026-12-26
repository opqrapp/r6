#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
output="$PWD/.build"
# Launching the dev app must not replace the header being imported by the test compiler.
if [[ ${1:-} == --test ]]; then output="$output/checks-core"; fi
mkdir -p "$output"
cd packages/outline
export PATH="$PATH:$HOME/.blood/bin"
if [[ "${1:-}" == --test ]]; then
  # Blood 0.0.22's test linker cannot read the arm64e.x1 target in the macOS 27 SDK.
  sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
  if [[ -d "$sdk" ]]; then export SDKROOT="${SDKROOT:-$sdk}"; fi
  blood test --release
fi
blood build outline --release --target macos-arm64 --emit staticlib \
  --emit-header "$output/outline.h" -o "$output/liboutline.a"
