import AppKit

@MainActor
func checkDisjointRows() throws {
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
