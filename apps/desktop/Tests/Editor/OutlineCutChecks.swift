import AppKit

@MainActor
func checkOutlineCut() throws {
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
