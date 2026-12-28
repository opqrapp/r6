import AppKit

@MainActor
func checkCompletedCaret() throws {
    let editor = OutlineEditor(frame: NSRect(x: 0, y: 0, width: 420, height: 300))
    let rows = [
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞")]),
        WorkspaceRow(depth: 0, content: [.init(type: .style, style: .checked), .init(type: .text, text: "부모")]),
        WorkspaceRow(depth: 1, content: [.init(type: .style, style: .unchecked), .init(type: .text, text: "자식")]),
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "뒤")])
    ]
    try editor.loadWorkspace(rows)
    let parent = editor.outline.rows[1].id, child = editor.outline.rows[2].id, next = editor.outline.rows[3].id
    editor.restore(.init(child, 1))
    editor.setHidesCompletedRows(true)
    precondition(editor.string == "앞\n뒤" && editor.selection().first == next && !editor.isOutlineMode)

    // Showing the filtered rows must not add them to a previous text selection.
    editor.setSelectedRange(NSRange(location: 0, length: editor.string.utf16.count))
    editor.setHidesCompletedRows(false)
    precondition(editor.selectedRange().length == 0 && editor.selection().first == next)

    editor.focus(on: 1)
    editor.restore(.init(child, 1))
    editor.setHidesCompletedRows(true)
    precondition(editor.completionScopeIsEmpty && editor.focusID == parent)
    precondition(editor.selection().first == child && editor.selection().start == 1)
    editor.setHidesCompletedRows(false)
    precondition(editor.focusID == parent && editor.string == "부모\n자식")
    precondition(editor.selection().first == child && editor.selection().start == 1)

    editor.setHidesCompletedRows(true)
    try editor.navigate(to: rows[2].id)
    precondition(!editor.hidesCompletedRows && editor.focusID == child && editor.string == "자식")
    let saved = try editor.workspaceRows()
    precondition(saved == rows)
}
