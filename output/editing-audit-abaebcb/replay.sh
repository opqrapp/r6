#!/bin/bash
# Reuse the audit's isolated window and private viewport actions from abaebcb.
set -euo pipefail
cd "$(dirname "$0")/../.."
./script/build_core.sh
audit=apps/desktop/Tests/EditingAudit
scratch=$(mktemp -d .build/seed-replay.XXXXXXXX)
trap 'rm -f "$scratch/main.swift" "$scratch/check"; rmdir "$scratch"' EXIT
{
    sed '/^@MainActor func document/,$d' "$audit/main.swift"
    sed -n '1,/^}/p' "$audit/Stress.swift"
    cat "$audit/ViewportStress.swift"
    cat <<'SWIFT'

@MainActor func checkBranches() throws -> Bool {
    try loadRows([(0,"A"), (1,"B"), (1,"C"), (1,"D"), (0,"E"), (5,"F"), (5,"G")])
    let before = try view.fileData()
    let ranges = ["C", "E"].map { NSValue(range: (view.string as NSString).range(of: $0)) }
    view.setSelectedRanges(ranges, affinity: .downstream, stillSelecting: false)
    view.toggleOutlineMode(nil)
    precondition(view.isOutlineMode && view.selectedRanges == ranges)
    view.moveRowUp(nil)
    let stored = try view.fileData()
    let rows = try Outline(data: stored).rows
    let order = rows.map(\.text).joined()
    let ok = order == "EFGACBD" && rows.map(\.depth) == [0,1,1,0,1,1,1]
    print(ok ? "PASS" : "FAIL", "271828183/260 reduced", order, "expected EFGACBD")
    if stored != before {
        view.undo(nil)
        try view.verifySaved(before)
        view.redo(nil)
        try view.verifySaved(stored)
    }
    return ok
}

// Match the scrollbar width used when the clipping was first observed.
scroll.scrollerStyle = .legacy
print("motion", view.motionEnabled)
var failed = try checkBranches() ? 0 : 1
for (name, scenario, path) in [("161803399/43", 1, "tbsUTi"),
                               ("161803399/81", 11, "jljhq"),
                               ("244948973/53", 11, "BjjBtNw가jZ")] {
    try startViewport(scenario)
    for op in path {
        try performViewport(op)
        settle(0.18)
    }
    settle(0.91)
    let issues = viewportObservations()
    print(issues.isEmpty ? "PASS" : "FAIL", name, path, issues.sorted(),
          "caret", caret(), "bottom", view.visibleRect.maxY)
    if !issues.isEmpty { failed += 1 }
}
print("failed", failed)
if failed != 0 { exit(1) }
SWIFT
} > "$scratch/main.swift"
source ./script/swift_sources.sh
build_swift_highlight
collect_swift_sources replay "$scratch/main.swift"
xcrun swiftc -O -j 5 -swift-version 6 -target arm64-apple-macos15.0 \
    "${highlight_flags[@]}" -import-objc-header .build/outline.h "${sources[@]}" .build/liboutline.a -o "$scratch/check"
result=0
"$scratch/check" || result=$?
"$scratch/check" --no-motion || result=$?
exit "$result"
