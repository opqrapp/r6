import Foundation

// The reference always gives Blood the entire preorder, including every ancestor and sibling.
private func sameBufferRow(_ a: Row, _ b: Row) -> Bool {
    a.id == b.id && a.depth == b.depth && a.style == b.style && a.language == b.language
        && a.text.utf8.elementsEqual(b.text.utf8)
}

@MainActor
private func compareEdit(_ actual: (Outline, UInt64)?, _ focus: UInt64,
                         _ reference: OutlineBuffer, _ operation: String) throws {
    if focus == 0 {
        precondition(actual == nil, operation)
        return
    }
    let expected = try reference.rows()
    guard let (result, id) = actual else { preconditionFailure(operation) }
    precondition(id == focus && result.rows.elementsEqual(expected, by: sameBufferRow), operation)
}

@MainActor
func checkOutlineBufferEdits() throws {
    let depths = [0, 1, 2, 3, 2, 1, 0, 0, 1, 1, 2, 3, 2, 0, 0, 1]
    let rows = depths.enumerated().map { i, depth in
        var row = Row(id: UInt64(i + 1), depth: depth, text: i == 0 ? "" : "가\(i)")
        if i == 1 { row.style = .numbered }
        if i == 3 {
            row.style = .code
            row.language = "swift"
            row.text = "a\u{2028}b"
        }
        return row
    }
    let one: [(Edit, String)] = [
        (.split, "왼쪽\n오른쪽"), (.split, "\n다음"), (.splitChild, "부모\n자식"),
        (.backspace, ""), (.firstChild, ""), (.replace, "\u{1100}\u{1161}1"),
        (.replace, "앞\n뒤"), (.upRows, "2"), (.downRows, "2"),
    ]
    let many: [(Edit, String)] = [
        (.indent, ""), (.outdent, ""), (.up, ""), (.down, ""), (.duplicate, ""),
        (.deleteRows, ""), (.newRow, ""), (.indentRows, ""), (.outdentRows, ""),
        (.upRows, ""), (.downRows, ""), (.groupRows, ""), (.replace, "합치기"),
        (.paste, "붙임\n하위\n\t아래"), (.pasteRows, "\t먼저\n\t\t아래"),
        (.replaceParagraphs, "본문\n바꿈"),
    ]
    let outline = try Outline(preorder: rows)
    let nextID = UInt64(rows.count + 1)
    for i in rows.indices {
        for end in Set([i, min(i + 1, rows.count - 1), min(i + 4, rows.count - 1), rows.count - 1]).sorted() {
            let range = i...end
            for (op, text) in (i == end ? one + many : many) {
                let reference = try OutlineBuffer(rows, nextID: nextID)
                let focus = try reference.apply(op, range, text)
                try compareEdit(outline.editing(op, range, text), focus, reference, "\(op) \(range) \(text)")
            }
        }
        for target in [0, 2, 6, 10, rows.count - 1] {
            for placement in [BranchPlacement.before, .after, .firstChild] {
                for copy in [false, true] {
                    let reference = try OutlineBuffer(rows, nextID: nextID)
                    let focus = try reference.place(i, placement, target: target, copy: copy)
                    let actual = try outline.placingBranch(at: i, placement, target: target, copy: copy)
                    try compareEdit(actual, focus, reference, "\(i) \(placement) \(target) copy=\(copy)")
                }
            }
        }
    }
    try checkDisjointEdits(outline, rows, nextID)
    precondition(outline.rows.elementsEqual(rows, by: sameBufferRow))
    try checkBufferAllocation()
    try checkLargeBranchMoves()
}

@MainActor
private func checkLargeBranchMoves() throws {
    var rows: [Row] = []
    @discardableResult
    func append(_ depth: Int, descendants: Int = 0) -> Int {
        let start = rows.count
        for offset in 0...descendants {
            let level = offset == 0 ? depth : depth + 1 + (offset - 1) % 3
            let id = UInt64(rows.count + 1)
            rows.append(Row(id: id, depth: level, text: "가지\(id)"))
        }
        return start
    }
    append(0)
    let first = append(1, descendants: 192)
    let middle = append(1, descendants: 129)
    let last = append(1, descendants: 160)
    let parent = append(0)
    let cousin = append(1, descendants: 68)
    append(1)
    let end = append(0)
    let source = try Outline(preorder: rows)
    let nextID = UInt64(rows.count + 1)

    // The final row of a selection may be inside the last selected branch.
    let moves: [(Edit, ClosedRange<Int>)] = [
        (.up, middle...middle), (.down, first...first),
        (.up, middle...(last + 70)), (.down, first...(middle + 80)),
        (.up, cousin...cousin), (.down, last...last),
        // Same depth at both ends, but a shallower ancestor separates them.
        (.up, middle...cousin), (.down, middle...cousin),
    ]
    for (op, range) in moves {
        let full = try OutlineBuffer(rows, nextID: nextID)
        let focus = try full.apply(op, range, "")
        let actual = try source.editing(op, range)
        try compareEdit(actual, focus, full, "large \(op) \(range)")
        if range.contains(parent) { precondition(actual == nil) }
    }

    let placements: [(Int, BranchPlacement, Int)] = [
        (first, .after, last), (last, .before, first), (first, .after, end),
        (last, .firstChild, parent), (middle, .firstChild, middle + 100),
    ]
    for (from, placement, to) in placements {
        for copy in [false, true] {
            let full = try OutlineBuffer(rows, nextID: nextID)
            let focus = try full.place(from, placement, target: to, copy: copy)
            let actual = try source.placingBranch(at: from, placement, target: to, copy: copy)
            try compareEdit(actual, focus, full, "large \(from) \(placement) \(to) copy=\(copy)")
        }
    }
    precondition(source.rows.elementsEqual(rows, by: sameBufferRow))
}

@MainActor
private func checkDisjointEdits(_ outline: Outline, _ rows: [Row], _ nextID: UInt64) throws {
    let ranges = [(rows: 4...4, neighbor: ""), (rows: 9...9, neighbor: "")]
    for op in [Edit.up, .deleteRows, .duplicate] {
        let full = try OutlineBuffer(rows, nextID: nextID)
        var ids = [UInt64](repeating: 0, count: ranges.count)
        for i in (op == .up ? [0, 1] : [1, 0]) {
            ids[i] = try full.apply(op, ranges[i].rows, ranges[i].neighbor)
        }
        let actual = try outline.editingRows(op, ranges)
        let expected = try full.rows()
        precondition(!ids.contains(0) && actual?.1 == ids)
        precondition(actual?.0.rows.elementsEqual(expected, by: sameBufferRow) == true)
    }

    for paste in [false, true] {
        let full = try OutlineBuffer(rows, nextID: nextID)
        let text = paste ? "붙임\n\t하위" : "\u{1100}\u{1161}1"
        let edits = [(rows: 1...1, text: text), (rows: 13...13, text: "끝")]
        _ = try full.apply(.replace, 13...13, "끝")
        let focus = try full.apply(paste ? .paste : .replace, 1...1, text)
        if paste { _ = try full.apply(.replace, 2...2, "하위!") }
        let actual = try outline.replacing(edits, pasting: paste, suffix: paste ? "!" : "")
        try compareEdit(actual, focus, full, "disjoint paste=\(paste)")
    }
}

@MainActor
private func checkBufferAllocation() throws {
    // Cross a leaf boundary and remove the highest ID before allocating in a distant window.
    let rows = (0..<128).map { Row(id: UInt64($0 + 1), depth: $0 % 4, text: "행\($0)") }
    let base = try Outline(preorder: rows)
    let full = try OutlineBuffer(rows, nextID: 129)
    var outline = base
    let edits: [(Edit, ClosedRange<Int>, String)] = [
        (.split, 63...63, "가\n나"), (.deleteRows, 64...64, ""), (.newRow, 1...1, ""),
        (.deleteRows, 61...67, ""), (.paste, 0...0, "가\n\t나"),
    ]
    for (op, range, text) in edits {
        let focus = try full.apply(op, range, text)
        let actual = try outline.editing(op, range, text)
        try compareEdit(actual, focus, full, "chain \(op) \(range)")
        guard let (next, _) = actual else { preconditionFailure() }
        outline = next
    }
    let fork = try base.editing(.newRow, 1...1)
    precondition(fork?.1 == 129 && base.rows.elementsEqual(rows, by: sameBufferRow))
}
