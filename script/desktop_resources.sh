# Source this file at the repository root.
set_desktop_name() {
    local contents="$1" name="$2"
    local strings="$contents/Resources/en.lproj/InfoPlist.strings"
    # AppKit uses the fixed CFBundleName in Info.plist for the app menu.
    plutil -replace CFBundleDisplayName -string "$name" "$contents/Info.plist"
    mkdir -p "${strings%/*}"
    plutil -create binary1 "$strings"
    plutil -insert R6ProductName -string dotbeam "$strings"
    plutil -insert CFBundleDisplayName -string "$name" "$strings"
}

copy_ui3_resources() {
    local source=packages/desktop-ui/Resources
    mkdir -p "$1/Fonts"
    cp "$source"/Inter/Inter-{Regular,Medium,SemiBold}.ttf "$1/Fonts/"
    cp "$source/Inter/LICENSE.txt" "$1/Inter-LICENSE.txt"
    cp "$source/UI3.md" "$1/"
}

copy_desktop_resources() {
    local icon
    case "${2:-}" in
        dev) icon=AppIconDev.icns ;;
        prod) icon=AppIcon.icns ;;
        *) echo "알 수 없는 데스크톱 빌드 종류입니다. ${2:-}" >&2; return 2 ;;
    esac
    copy_ui3_resources "$1"
    cp "apps/desktop/Resources/Brand/$icon" "$1/AppIcon.icns"
    cp apps/desktop/Resources/Brand/GoogleSignIn.png "$1/"
    cp apps/desktop/Vendor/SyntaxGrammars/LICENSE "$1/SyntaxGrammars-LICENSE.txt"
    cp apps/desktop/Vendor/NanumSquareNeo/NanumSquareNeoOTF-{Rg,Bd,Eb}.otf "$1/Fonts/"
    cp apps/desktop/Vendor/NanumSquareNeo/LICENSE "$1/NanumSquareNeo-LICENSE.txt"
    # Local builds reuse the previous app bundle.
    rm -f "$1/Logo.png" "$1/SwiftHighlight-LICENSE.txt" "$1/Prism.js" "$1/Prism-LICENSE.txt"
}
