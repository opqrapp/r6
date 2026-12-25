#!/usr/bin/env bash
set -euo pipefail
cd -P "$(dirname "$0")/../.."
mkdir -p .build
cd .build

version=2.11.1
archive="Sparkle-$version.tar.xz"
sha256=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
stage=$(mktemp -d sparkle.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT

# Cache only the archive. Verify and unpack it again before using any tools.
if [[ ! -f "$archive" ]]; then
  curl --fail --location --silent --show-error --proto '=https' --retry 3 --max-time 120 \
    "https://github.com/sparkle-project/Sparkle/releases/download/$version/$archive" \
    --output "$stage/$archive"
  mv "$stage/$archive" "$archive"
fi
if ! echo "$sha256  $archive" | shasum -a 256 -c -; then
  rm -f "$archive"
  exit 1
fi
tar -xf "$archive" -C "$stage" ./Sparkle.framework ./bin ./LICENSE
codesign --verify --deep --strict "$stage/Sparkle.framework"
rm -rf sparkle
mv "$stage" sparkle
