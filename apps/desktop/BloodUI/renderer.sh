# Sourced from build.sh. Blood 0.0.27 keeps packages outside the checkout.
# New machines need a provenance receipt before --frozen can validate the cache.
renderer_path() (
    set -euo pipefail
    local root="$PWD/$ui" stage
    stage=$(mktemp -d "$PWD/$out/packages.XXXXXXXX")
    trap 'find "$stage" -depth -delete' EXIT
    cp "$root"/package.{blood,lock} "$stage/"
    cd "$stage"
    # Fetch against a disposable copy. Never accept a newly resolved lock.
    blood pkg fetch >&2
    cmp package.lock "$root/package.lock" >&2
    blood pkg fetch --frozen >/dev/null
    blood pkg info ui --json | /usr/bin/jq -er 'select(.cached) | .cache_path'
)

renderer=$(renderer_path)
digest=${renderer##*/}
[[ "$digest" =~ ^[0-9a-f]{64}$ && -s "$renderer/mac/metal_mac.m" ]]
# Keep the Makefile inputs relative, even for a package cache containing spaces.
mac="$out/ui-$digest"
ln -sfn "$renderer/mac" "$mac"
