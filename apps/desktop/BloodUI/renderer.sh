# Both the app renderer and deskui use the kit's pinned Blood packages.
ui_package_path() (
    cd packages/desktop-ui
    blood pkg info "$1" --json | /usr/bin/jq -er 'select(.cached) | .cache_path'
)

stage_ui_packages() {
    local stage=$1 root=packages/desktop-ui name cache
    # A cold cache needs a provenance receipt. Resolve only in a disposable copy.
    mkdir "$stage/gallery"
    cp "$root"/{workspace.blood,package.lock} "$stage/"
    cp "$root/gallery/package.blood" "$stage/gallery/"
    cp -R "$root/kit" "$stage/"
    (cd "$stage" && blood pkg fetch >&2)
    cmp "$root/package.lock" "$stage/package.lock"
    (cd "$root" && blood pkg fetch --frozen >&2)
    rm "$stage/package.lock" "$stage/gallery/package.blood"
    rmdir "$stage/gallery"

    # Blood 0.0.27 cannot archive framework flags. Use the pure View backend
    # in the archive and link metal_mac.m separately with our font smoothing.
    # Blood requires the entire ui.* namespace to come from the same workspace.
    local packages=(abi color gpu motion ui ui.authority ui.doc ui.handoff ui.render_plan ui.tokens)
    for name in "${packages[@]}"; do
        cache=$(ui_package_path "$name")
        cp -R "$cache" "$stage/$name"
        find "$stage/$name" -name '*_tests.blood' -delete
        sed -i '' -E '
            /test_deps:/d
            /macos: Link \{/,/^        \}/d
            s|Dep \{ name: "([^"]+)" \}|Dep { name: "\1", source: .Path { path: "../\1" } }|g
        ' "$stage/$name/package.blood"
    done
    sed -i '' '
        /name: "motion"/s|source: .Blood|source: .Path { path: "../motion" }|
        /name: "ui"/,+1 s|source: .Blood|source: .Path { path: "../ui" }|
        /allow_callbacks:/d
    ' "$stage/kit/package.blood"
    {
        printf 'Workspace {\n    members: ["kit", "outline"'
        printf ', "%s"' "${packages[@]}"
        printf ']\n    toolchain: "0.0.27"\n}\n'
    } > "$stage/workspace.blood"
}

# The post-pass API changes framebufferOnly. Observe the main drawable just
# before both on-screen commit paths, without editing the shared package cache.
stage_observed_renderer() {
    local source=$1 target=$2
    if ! LC_ALL=C awk '
        $0 == "            if (sync_transaction) {" &&
            previous == "            release_windowed_offscreen(m, false);" {
            print "            HGObserveFrame(m->layer, drawable, cb);"
            matches++
        }
        { previous = $0; print }
        END { if (matches != 1) exit 1 }
    ' "$source" > "$target.next"; then
        rm -f "$target.next"
        echo "Metal 렌더러의 화면 제출 지점을 확인하지 못했습니다." >&2
        return 1
    fi
    if cmp -s "$target.next" "$target"; then
        rm "$target.next"
    else
        mv "$target.next" "$target"
    fi
}
