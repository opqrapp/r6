# Source this file at the repository root. Each target has its own main.swift.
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
        audit) append_swift_directory apps/desktop/Tests/EditingAudit ;;
        replay) sources+=("$2") ;;
        *) echo "알 수 없는 Swift 빌드 대상: $1" >&2; return 2 ;;
    esac

    # Swift and the incremental output map identify source files by basename.
    /usr/bin/jq -n --args '
        $ARGS.positional | group_by(split("/") | last | ascii_downcase)[] |
        select(length > 1) | error("Swift 파일 이름이 중복됩니다: " + join(", "))
    ' "${sources[@]}"
}
