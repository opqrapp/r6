import AppKit

@MainActor
func checkDisjointRows() throws {
    try checkFoldedRowMoves()
    try checkFoldedOutdent()
    let parent = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "집중")])
    let first = WorkspaceRow(depth: 1, content: [.init(type: .style, style: .code, language: "swift"),
                                                .init(type: .text, text: "A\n\t🦊")])
    let child = WorkspaceRow(depth: 2, content: [.init(type: .file, assetID: "file", name: "본문.pdf")])
    let last = WorkspaceRow(depth: 2, content: [.init(type: .text, text: "끝")])
    let outside = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "바깥")])
    for title in ["B", ""] {
        let second = WorkspaceRow(depth: 1, content: title.isEmpty ? [] : [.init(type: .text, text: title)])
        let source = [parent, first, child, second, last, outside]
        try editor.loadWorkspace(source)
        editor.focusInRow(nil)
        let focus = editor.focusID
        if !title.isEmpty { editor.fold(true, at: 3) }
        let ranges = [1, 3].map { NSValue(range: NSRange(location: editor.lines[$0].start, length: 1)) }
        editor.setSelectedRanges(ranges, affinity: .downstream, stillSelecting: false)
        editor.toggleOutlineMode(nil)
        editor.duplicateRows(nil)
        let copies = try editor.workspaceRows()
        precondition(copies.count == 10 && Set(copies.map(\.id)).count == copies.count)
        precondition(editor.selectedRowGroups == [3...4, 7...8] && editor.focusID == focus)
        precondition(editor.lines.last?.controls.collapsed == !title.isEmpty)
        editor.undo(nil)
        let restored = try editor.workspaceRows()
        precondition(restored == source && editor.selectedRanges == ranges)
        editor.redo(nil)
        let repeated = try editor.workspaceRows()
        precondition(repeated == copies && editor.selectedRowGroups == [3...4, 7...8])
        editor.deleteRows(nil)
        let originals = try editor.workspaceRows()
        precondition(originals == source && editor.focusID == focus)
        editor.undo(nil)
        editor.undo(nil)

        // Both sibling branches fill the rest of the focused view.
        editor.deleteRows(nil)
        let remaining = try editor.workspaceRows()
        precondition(remaining == [parent, outside] && editor.focusID == focus)
        precondition(editor.string == "집중" && editor.selectedRange() == NSRange(location: 0, length: 0))
        editor.undo(nil)
        let undone = try editor.workspaceRows()
        precondition(undone == source && editor.selectedRanges == ranges && editor.focusID == focus)
        editor.redo(nil)
        precondition(editor.string == "집중" && editor.focusID == focus)
    }
}

@MainActor
private func checkFoldedRowMoves() throws {
    let rows = [("F", 0), ("X", 1), ("x", 2), ("A", 0), ("B", 1), ("Z", 0), ("z", 1)].map {
        WorkspaceRow(depth: $1, content: [.init(type: .text, text: $0)])
    }
    for up in [false, true] {
        for bothFolded in [false, true] {
            try editor.loadWorkspace(rows)
            editor.fold(true, at: 5)
            if bothFolded { editor.fold(true, at: 3) }
            editor.fold(true, at: 1)
            editor.fold(true, at: 0)
            let before = editor.visibility.folded
            let caret = NSRange(location: up ? editor.lines[1].start : 0, length: 0)
            editor.setSelectedRange(caret)
            if up { editor.moveRowUp(nil) } else { editor.moveRowDown(nil) }

            // B must not disappear under F or get deleted with it in text mode.
            let moved = try editor.workspaceRows()
            let expected = bothFolded ? "A\nF\nZ" : "A\nF\nX\nB\nZ"
            precondition(editor.string == expected)
            precondition(editor.visibility.folded == (bothFolded ? before : before.subtracting([editor.outline.rows[1].id])))
            editor.undo(nil)
            let restored = try editor.workspaceRows()
            precondition(restored == rows && editor.visibility.folded == before && editor.selectedRange() == caret)
            editor.redo(nil)
            let repeated = try editor.workspaceRows()
            precondition(repeated == moved && editor.string == expected)
            if !up && !bothFolded {
                editor.deleteRows(nil)
                let remaining = try editor.workspaceRows()
                precondition(remaining.contains(where: { $0.id == rows[4].id }))
            }
        }
    }
}

@MainActor
private func checkFoldedOutdent() throws {
    let rows = [("P", 0), ("F", 1), ("X", 2), ("B", 1), ("Z", 0)].map {
        WorkspaceRow(depth: $1, content: [.init(type: .text, text: $0)])
    }
    try editor.loadWorkspace(rows)
    editor.fold(true, at: 1)
    let caret = NSRange(location: editor.lines[1].start, length: 0)
    editor.setSelectedRange(caret)
    editor.outdentRow(nil)
    let after = try editor.workspaceRows()
    precondition(after.map(\.id) == rows.map(\.id) && after.map(\.depth) == [0, 0, 1, 1, 0])
    precondition(editor.string == "P\nF\nX\nB\nZ")
    editor.undo(nil)
    let restored = try editor.workspaceRows()
    precondition(restored == rows && editor.string == "P\nF\nB\nZ" && editor.selectedRange() == caret)
    editor.redo(nil)
    editor.deleteRows(nil)
    let remaining = try editor.workspaceRows()
    precondition(remaining.contains(where: { $0.id == rows[3].id }))
}
