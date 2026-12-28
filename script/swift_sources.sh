# Source this file at the repository root. Each target has its own main.swift.
set_desktop_name() {
    local contents="$1" name="$2" product=PadoPado key
    local strings="$contents/Resources/en.lproj/InfoPlist.strings"
    # Info.plist declares Korean. The English resource adds a localized name without renaming the app.
    mkdir -p "${strings%/*}"
    plutil -create binary1 "$strings"
    plutil -insert R6ProductName -string "$product" "$strings"
    for key in CFBundleName CFBundleDisplayName; do
        plutil -replace "$key" -string "$name" "$contents/Info.plist"
        plutil -insert "$key" -string "$product${name#파도파도}" "$strings"
    done
}

copy_desktop_resources() {
    local icon
    case "${2:-}" in
        dev) icon=AppIconDev.icns ;;
        prod) icon=AppIcon.icns ;;
        *) echo "알 수 없는 데스크톱 빌드 종류입니다. ${2:-}" >&2; return 2 ;;
    esac
    mkdir -p "$1/Fonts"
    cp "apps/desktop/Resources/Brand/$icon" "$1/AppIcon.icns"
    cp apps/desktop/Sources/Auth/GoogleSignIn.png "$1/"
    cp apps/desktop/Vendor/SwiftHighlight/LICENSE "$1/SwiftHighlight-LICENSE.txt"
    cp apps/desktop/Vendor/NanumSquareNeo/NanumSquareNeoOTF-{Rg,Bd,Eb}.otf "$1/Fonts/"
    cp apps/desktop/Vendor/NanumSquareNeo/LICENSE "$1/NanumSquareNeo-LICENSE.txt"
    # Local builds reuse the previous app bundle.
    rm -f "$1/Logo.png" "$1/Prism.js" "$1/Prism-LICENSE.txt"
}

# Keep tokenization optimized even when the editor is built with -Onone.
build_swift_highlight() {
    local LC_ALL=C compiler sdk key cache
    local root=apps/desktop/Vendor/SwiftHighlight/Sources/SwiftHighlight
    local files=("$root"/*.swift "$root"/*/*.swift)
    local flags=(-O -whole-module-optimization -swift-version 6 -target arm64-apple-macos15.0
        -enable-upcoming-feature ExistentialAny -parse-as-library -module-name SwiftHighlight
        -emit-library -static -emit-module)
    compiler=$(xcrun swiftc -print-target-info)
    sdk=$(xcrun --show-sdk-path)
    key=$({
        printf '%s\n' "$compiler" "$sdk" "${flags[@]}"
        shasum -a 256 "${files[@]}"
    } | shasum -a 256)
    cache=".build/highlight/${key%% *}"
    highlight_flags=(-I "$cache" "$cache/libSwiftHighlight.a")
    if [[ -s "$cache/SwiftHighlight.swiftmodule" && -s "$cache/libSwiftHighlight.a" ]]; then
        return
    fi

    # Publish only complete artifacts, including when tests and the app build concurrently.
    mkdir -p "$cache"
    (
        stage=$(mktemp -d "$cache/build.XXXXXXXX")
        trap 'rm -rf "$stage"' EXIT
        xcrun swiftc "${flags[@]}" "${files[@]}" -emit-module-path "$stage/SwiftHighlight.swiftmodule" \
            -o "$stage/libSwiftHighlight.a"
        # A concurrent build may already be linking this cache entry.
        mv -n "$stage"/* "$cache/"
    )
}

append_swift_directory() {
    local path
    for path in "$1"/*; do
        # The audit is compiled separately from the regular desktop checks.
        if [[ "$path" == apps/desktop/Tests/EditingAudit ]]; then
            continue
        elif [[ -d "$path" && ! -L "$path" ]]; then
            append_swift_directory "$path"
        elif [[ "$path" == *.swift && -f "$path" ]]; then
            sources+=("$path")
        fi
    done
}

collect_swift_sources() {
    local LC_ALL=C
    sources=()
    append_swift_directory packages/outline-swift/Sources
    append_swift_directory apps/desktop/Sources
    case "$1" in
        app) sources+=(apps/desktop/main.swift) ;;
        checks)
            append_swift_directory packages/outline-swift/Tests
            append_swift_directory apps/desktop/Tests
            ;;
        audit)
            append_swift_directory apps/desktop/Tests/Support
            append_swift_directory apps/desktop/Tests/EditingAudit
            ;;
        replay) sources+=("$2") ;;
        *) echo "알 수 없는 Swift 빌드 대상: $1" >&2; return 2 ;;
    esac

    # Swift and the incremental output map identify source files by basename.
    /usr/bin/jq -n --args '
        $ARGS.positional | group_by(split("/") | last | ascii_downcase)[] |
        select(length > 1) | error("Swift 파일 이름이 중복됩니다: " + join(", "))
    ' "${sources[@]}"
}
