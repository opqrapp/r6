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
  blood test --release
fi
blood build outline --release --target macos-arm64 --emit staticlib \
  --emit-header "$output/outline.h" -o "$output/liboutline.a"
