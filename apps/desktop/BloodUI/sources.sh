# The compiler combines the editor and the desktop services in one namespace.
# Keep the same source list for development, release and driver builds.
desktop_sources() {
    local src=$1
    sources=(packages/outline/*.blood
             "$src"/{Core,Scene,Shell,Editor,Components,Services,Storage,Backend,Sync,Private,Account,Search,Transfer}/*.blood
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
