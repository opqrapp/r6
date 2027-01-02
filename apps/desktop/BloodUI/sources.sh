# The compiler combines the editor and the desktop services in one namespace.
# Keep the same source list for development, release and driver builds.
desktop_sources() {
    local src=$1
    sources=(packages/outline/*.blood
             "$src"/{Core,Scene,Shell,Editor,Inspection,Profiling,Feedback,Components,Services,Storage,Backend,Sync,Private,Account,Search,Transfer}/*.blood
             "$src"/Tests/fixtures.blood)
}

check_blood_basenames() {
    # Staging must not overwrite another feature's file on case-insensitive APFS.
    /usr/bin/jq -n --args '
        $ARGS.positional | group_by(split("/") | last | ascii_downcase)[] |
        select(length > 1 and (.[0] | endswith("/package.blood") | not)) |
        error("Blood 파일 이름이 중복됩니다: " + join(", "))
    ' "$@"
}

stage_command_codes() {
    local src=$1 stage=$2
    awk -f "$src/command_codes.awk" "$src/Native/CommandCodes.h" > "$stage/command_codes.generated.blood"
    awk -v store=1 -f "$src/command_codes.awk" "$src/Native/StoreCodes.h" > "$stage/store_codes.generated.blood"
}

stage_desktop_manifest() {
    # The standalone updates suite still uses the original package and toolchain.
    sed '/^    toolchain:/c\
    deps: [\
        Dep { name: "deskui", source: .Path { path: "../kit" } }\
        Dep { name: "ui", source: .Path { path: "../ui" }, allow_ffi: true }\
        Dep { name: "ui.authority", source: .Path { path: "../ui.authority" } }\
    ]
' "$1" > "$2/package.blood"
}

stage_desktop_workspace() {
    local src=$1 stage=$2
    shift 2
    check_blood_basenames "${sources[@]}" "$@"
    mkdir "$stage/outline"
    cp "${sources[@]}" "$@" "$stage/outline/"
    stage_command_codes "$src" "$stage/outline"
    awk -f "$src/Inspection/terms.awk" "$src/../../../docs/ui-glossary.md" > "$stage/outline/ui_terms.generated.blood"
    stage_desktop_manifest "$src/Core/package.blood" "$stage/outline"
    source "$src/renderer.sh"
    stage_ui_packages "$stage"
}
