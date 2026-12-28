import AppKit

@MainActor
func checkOutlineCut() throws {
    try checkCompletedEditProtection()
    let previous = editor.workspaceID
    defer { editor.workspaceID = previous }
    editor.workspaceID = UUID().uuidString
    let first = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞")])
    let title = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .heading1),
                                                .init(type: .text, text: "제목")])
    let block = WorkspaceRow(depth: 1, content: [.init(type: .style, style: .code, language: "swift"),
                                                .init(type: .text, text: "\t코드\n    둘")])
    let file = WorkspaceRow(depth: 2, content: [.init(type: .file, assetID: "file", name: "견적.pdf")])
    let last = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "끝")])

    func select(_ index: Int) {
        editor.setSelectedRange(NSRange(location: editor.lines[index].start, length: 0))
    }

    func roundTrip(_ source: [WorkspaceRow], focused: Bool = false, all: Bool = false,
                   line: UInt = #line) throws {
        try editor.loadWorkspace(source)
        select(1)
        if focused {
            editor.focusInRow(nil)
            select(1)
        }
        editor.collapseRow(nil)
        editor.toggleOutlineMode(nil)
        if all { editor.selectAll(nil) }
        let visible = editor.string
        let groups = editor.selectedRowGroups
        let selection = editor.selectedRanges
        let focus = editor.focusID
        func verify() throws {
            let result = try editor.workspaceRows()
            precondition(result == source && editor.string == visible, "line \(line)")
            precondition(editor.isOutlineMode && editor.selectedRanges == selection, "line \(line)")
            precondition(editor.selectedRowGroups == groups && editor.focusID == focus, "line \(line)")
        }
        editor.cut(nil)
        let cut = try editor.workspaceRows()
        precondition(cut != source && !cut.flatMap(\.content).contains { $0.type == .file })
        editor.paste(nil)
        try verify()
        editor.undo(nil)
        let undone = try editor.workspaceRows()
        precondition(undone == cut && editor.isOutlineMode)
        editor.redo(nil)
        try verify()
        editor.undo(nil)
        editor.undo(nil)
        try verify()
    }
    try roundTrip([first, title, block, file])
    try roundTrip([first, title, block, file, last], focused: true)
    try roundTrip([first, title, block, file, last], all: true)

    // A different selection or a second paste inserts before the selected row.
    let source = [first, last, title, block, file]
    try editor.loadWorkspace(source)
    select(2)
    editor.toggleOutlineMode(nil)
    editor.cut(nil)
    select(0)
    editor.paste(nil)
    let moved = try editor.workspaceRows()
    precondition(moved.map(\.content) == [title, block, file, first, last].map(\.content))
    precondition(moved.map(\.depth) == [0, 1, 2, 0, 0])
    editor.undo(nil)
    editor.undo(nil)
    editor.cut(nil)
    editor.paste(nil)
    let restored = try editor.workspaceRows()
    precondition(restored == source)
    editor.paste(nil)
    let repeated = try editor.workspaceRows()
    precondition(repeated.count == 8 && Array(repeated.suffix(3)) == [title, block, file])
    precondition(Set(repeated.map(\.id)).count == repeated.count)

    // In-place typing leaves the outline object alive. The cut snapshot must
    // never erase that input even if the user returns to the same selection.
    try editor.loadWorkspace(source)
    select(2)
    editor.toggleOutlineMode(nil)
    editor.cut(nil)
    editor.toggleOutlineMode(nil)
    type("새")
    select(1)
    editor.toggleOutlineMode(nil)
    editor.paste(nil)
    precondition(editor.outline.rows.last?.text == "새끝")

    try editor.loadWorkspace(source)
    select(2)
    editor.toggleOutlineMode(nil)
    editor.cut(nil)
    editor.editingPasteboard.clearContents()
    editor.editingPasteboard.setString("다른 내용", forType: .string)
    editor.paste(nil)
    precondition(editor.outline.rows.map(\.text) == ["앞", "다른 내용", "끝"])
}

@MainActor
private func checkCompletedEditProtection() throws {
    let editor = OutlineEditor(frame: NSRect(x: 0, y: 0, width: 420, height: 300))
    let before = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞")])
    let after = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "뒤")])
    let completed = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .checked),
                                                     .init(type: .text, text: "완료")])
    let child = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "완료된 가지의 자식")])
    let source = [before, completed, child, after]
    try editor.loadWorkspace(source)
    editor.setHidesCompletedRows(true)
    let range = NSRange(location: 0, length: editor.string.utf16.count)
    editor.setSelectedRange(range)
    editor.replace(range, with: "")
    precondition(editor.selectedRange() == range)
    precondition(editor.excludingHiddenCompletedRows(from: 0...3) == [0...0, 3...3])

    editor.toggleOutlineMode(nil)
    editor.selectAll(nil)
    let selection = editor.selectedRanges
    let pasteboard = editor.editingPasteboard.changeCount
    editor.cut(nil)
    editor.deleteRows(nil)
    precondition(editor.selectedRanges == selection && editor.editingPasteboard.changeCount == pasteboard)
    let untouched = try editor.workspaceRows()
    precondition(untouched == source)

    editor.setSelectedRange(NSRange(location: 0, length: 0))
    precondition(editor.selectedRowGroups == [0...0])
    editor.deleteRows(nil)
    let remaining = try editor.workspaceRows()
    precondition(remaining == [completed, child, after])

    editor.restore(.init(editor.outline.rows[2].id, 0))
    editor.deleteBackward(nil)
    let afterBackspace = try editor.workspaceRows()
    precondition(afterBackspace == remaining)

    let completedChild = WorkspaceRow(depth: 1, content: completed.content)
    let branch = [before, completedChild, after]
    try editor.loadWorkspace(branch)
    editor.setHidesCompletedRows(true)
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.deleteRows(nil)
    let retainedChild = try editor.workspaceRows()
    precondition(retainedChild == branch)

    let end = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "끝")])
    let nextBranch = [before, after, completedChild, end]
    try editor.loadWorkspace(nextBranch)
    editor.setHidesCompletedRows(true)
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.moveRowDown(nil)
    let retainedParent = try editor.workspaceRows()
    precondition(retainedParent == nextBranch)
    try checkHiddenChildParents()
}

@MainActor
private func checkHiddenChildParents() throws {
    let editor = OutlineEditor(frame: NSRect(x: 0, y: 0, width: 420, height: 300))
    let source = [
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞")]),
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "부모")]),
        WorkspaceRow(depth: 1, content: [.init(type: .text, text: "자식")]),
        WorkspaceRow(depth: 1, content: [.init(type: .style, style: .checked), .init(type: .text, text: "완료")])
    ]
    try editor.loadWorkspace(source)
    editor.setHidesCompletedRows(true)

    func verify(_ lines: ClosedRange<Int>, _ edit: () -> Void, line: UInt = #line) throws {
        let range = editor.textRange(lines)
        editor.setSelectedRange(range)
        edit()
        let result = try editor.workspaceRows()
        precondition(result == source && editor.selectedRange() == range, "line \(line)")
    }
    try verify(1...1) { editor.duplicateRows(nil) }
    try verify(2...2) { editor.outdentRow(nil) }
    try verify(1...2) { editor.deleteRows(nil) }
    try verify(1...2) { editor.groupRows(nil) }
    try verify(1...2) { editor.indentRow(nil) }
    try verify(1...2) { editor.moveRowUp(nil) }
    try verify(0...2) { editor.replace(editor.selectedRange(), with: "합침") }
    try verify(1...2) { editor.editSelections([editor.selectedRange()], pasting: "첫째\n둘째") }

    editor.editSelections([editor.textRange(1...2)], pasting: "첫째\n\t둘째")
    let indented = try editor.workspaceRows()
    precondition(indented.map(\.id) == source.map(\.id) && indented.map(\.depth) == source.map(\.depth))
    precondition(editor.string == "앞\n첫째\n둘째" && indented.last == source[3])

    // Joining the child into its own parent preserves the hidden sibling's parent.
    editor.replace(editor.textRange(1...2), with: "합침")
    let joined = try editor.workspaceRows()
    precondition(joined.map(\.id) == [source[0].id, source[1].id, source[3].id])
    precondition(joined.last == source[3])
}
