#!/bin/bash
# The beta test job and the VM must run the same Linux amd64 build.
set -euo pipefail
binary=$1
version=0.5.21
if [[ ! -x $binary || $("$binary" version) != "$version" ]]; then
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    curl -q -fsSL --retry 3 --max-time 180 -o "$tmp/ls.tgz" \
        "https://github.com/benbjohnson/litestream/releases/download/v$version/litestream-$version-linux-x86_64.tar.gz"
    (cd "$tmp" && echo 'c6bf22d41d4d33a1b7bdcab72babba74f412d20b3404ac4079dd32902c914cb6  ls.tgz' | sha256sum -c -)
    tar -xzf "$tmp/ls.tgz" -C "$tmp" litestream
    install -m 0755 "$tmp/litestream" "$binary.next"
    mv -Tf "$binary.next" "$binary"
fi
