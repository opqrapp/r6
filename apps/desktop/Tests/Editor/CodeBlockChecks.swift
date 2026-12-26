import AppKit

@MainActor
func checkCodeBlock() throws {
    let blank = try Outline().data()
    try editor.load(blank)
    for _ in 0..<3 { type("`") }
    let board = editor.editingPasteboard
    let plain = "\tif ready {\n    print(\"한글🟠\")\n\n}\n"
    board.clearContents()
    board.setString(plain.replacingOccurrences(of: "\n", with: "\r\n"), forType: .string)
    editor.paste(nil)
    let saved = try editor.fileData()
    let code = editor.outline.rows[0]
    precondition(code.storedText == plain && editor.lines.count == 1 && code.style == .code)
    precondition(editor.selectedRange().location == plain.utf16.count)
    editor.undo(nil)
    precondition(editor.string.isEmpty && editor.outline.rows[0].style == .code)
    editor.redo(nil)
    try editor.verifySaved(saved)

    editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
    let visible = editor.visibleRows()
    guard visible.count == 1, let row = visible.first, let button = row.codeCopyButton else {
        preconditionFailure("코드 블록 복사 버튼을 찾지 못함")
    }
    precondition(row.last.minY - row.first.minY >= 4 * 24 && button.minX > row.first.maxX)
    let selection = editor.selectedRange()
    let click = editor.convert(NSPoint(x: button.midX, y: button.midY), to: nil)
    let event = NSEvent.mouseEvent(with: .leftMouseDown, location: click, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                   clickCount: 1, pressure: 1)!
    editor.mouseDown(with: event)
    precondition(editor.selectedRange() == selection && board.string(forType: .string) == plain)
    editor.setSelectedRange(NSRange(location: 1, length: plain.utf16.count - 2))
    editor.copy(nil)
    precondition(board.string(forType: .string) == String(plain.dropFirst().dropLast()))

    editor.selectAll(nil)
    editor.copy(nil)
    try editor.load(blank)
    editor.paste(nil)
    try editor.verifySaved(saved)
    precondition(editor.selectedRange().location == plain.utf16.count)
    editor.undo(nil)
    try editor.verifySaved(blank)

    let parent = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "부모")])
    let child = WorkspaceRow(depth: 1, content: [.init(type: .style, style: .code, language: "swift"),
                                                 .init(type: .text, text: plain)])
    try editor.loadWorkspace([parent, child])
    editor.collapseRow(nil)
    editor.toggleOutlineMode(nil)
    editor.copy(nil)
    precondition(board.string(forType: .string) == "부모\n\t" + plain)
    editor.paste(nil)
    let rows = try editor.workspaceRows()
    precondition(rows.map(\.depth) == [0, 1, 0, 1])
    precondition(rows[1].content == child.content && rows[3].content == child.content)
    precondition(rows[1].id != rows[3].id)
    editor.undo(nil)
    let restored = try editor.workspaceRows()
    precondition(restored == [parent, child])
    try editor.load(blank)
    editor.paste(nil)
    precondition(editor.outline.rows.map(\.depth) == [0, 1])
    precondition(editor.outline.rows[1].storedText == plain && editor.outline.rows[1].language == "swift")
    let mixed = try editor.fileData()
    editor.selectAll(nil)
    editor.copy(nil)
    editor.paste(nil)
    try editor.verifySaved(mixed)
    try checkCodeButtonAttachment()
    try checkWholeRowPaste()
    try checkNestedBlockClipboard()
    try checkDisjointParagraphs()
    try checkOutlineCut()
    try checkCodeParagraphIndentation()
    print("코드 블록 화면 표시, 복사 버튼, 외부 줄바꿈과 접힌 가지 붙여넣기 통과")
}

@MainActor
private func checkWholeRowPaste() throws {
    let blank = try Outline().data()
    let parent = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "제목")])
    let task = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .checked),
                                                .init(type: .text, text: "    확인")])
    let title = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .heading2),
                                                 .init(type: .text, text: "\t안내")])
    let empty = WorkspaceRow(depth: 1, content: [.init(type: .style, style: .code, language: "swift")])
    try editor.loadWorkspace([parent, task, title, empty])
    editor.selectAll(nil)
    editor.copy(nil)
    try editor.load(blank)
    editor.paste(nil)
    let rows = editor.outline.rows
    precondition(rows.map(\.depth) == [0, 0, 0, 1] && rows.map(\.style) == [.normal, .checked, .heading2, .code])
    precondition(rows.map(\.text) == ["제목", "    확인", "\t안내", ""] && rows[3].language == "swift")
    editor.undo(nil)
    try editor.verifySaved(blank)
    editor.toggleOutlineMode(nil)
    editor.paste(nil)
    precondition(editor.outline.rows.dropLast().map(\.text) == rows.map(\.text))
    precondition(editor.outline.rows.dropLast().map(\.depth) == rows.map(\.depth))

    // The pasted hierarchy is byte-identical after removing its indentation.
    let code = WorkspaceRow(depth: 1, content: [.init(type: .style, style: .code, language: "swift"),
                                                .init(type: .text, text: "let x = 1\nprint(x)")])
    try editor.loadWorkspace([parent, code])
    editor.selectAll(nil)
    editor.copy(nil)
    let destination = [parent, WorkspaceRow(depth: 1, content: [])]
    try editor.loadWorkspace(destination)
    editor.selectAll(nil)
    editor.paste(nil)
    let pasted = try editor.workspaceRows()
    precondition(pasted[1].content == code.content && pasted.map(\.id) == destination.map(\.id))
    precondition(editor.selectedRange() == NSRange(location: editor.string.utf16.count, length: 0))
    editor.undo(nil)
    let undone = try editor.workspaceRows()
    precondition(undone == destination)
}

@MainActor
private func checkCodeParagraphIndentation() throws {
    let before = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞")])
    let after = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "뒤")])
    for body in ["한\n🟠", ""] {
        let code = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                                   .init(type: .text, text: body)])
        let rows = [before, code, after]
        try editor.loadWorkspace(rows)
        editor.setSelectedRange(NSRange(location: editor.lines[1].start, length: 0))
        editor.selectParagraph(nil)
        let selected = editor.selectedRange()
        precondition(NSMaxRange(selected) == editor.lines[2].start)
        editor.insertTab(nil)
        let indented = try editor.workspaceRows()
        precondition(indented.map(\.id) == rows.map(\.id) && indented.map(\.depth) == [0, 0, 0])
        precondition(indented[1].content.last?.text == (body.isEmpty ? "\t" : "\t한\n\t🟠"))
        precondition(NSMaxRange(editor.selectedRange()) == editor.lines[2].start)
        editor.insertBacktab(nil)
        let restored = try editor.workspaceRows()
        precondition(restored == rows && editor.selectedRange() == selected)
        editor.undo(nil)
        let undone = try editor.workspaceRows()
        precondition(undone == indented)
    }
}

@MainActor
private func checkCodeButtonAttachment() throws {
    let previous = editor.workspaceID
    defer { editor.workspaceID = previous }
    editor.workspaceID = UUID().uuidString
    let header = WorkspacePart(type: .style, style: .code, language: "swift")
    let file = WorkspacePart(type: .file, assetID: "report", name: "검토\n시안.pdf")
    let body = "코드\n\t👩🏽‍💻\u{e000}"
    let source = WorkspaceRow(depth: 0, content: [header, .init(type: .text, text: body), file])
    let child = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "제외")])
    try editor.loadWorkspace([source, child])
    editor.copyCode(id: editor.outline.rows[0].id)
    let plain = body + "[검토 시안.pdf]"
    precondition(editor.editingPasteboard.string(forType: .string) == plain)

    let blank = WorkspaceRow(depth: 0, content: [header])
    try editor.loadWorkspace([blank])
    editor.paste(nil)
    let same = try editor.workspaceRows()
    precondition(same.count == 1 && same[0].content == source.content)
    editor.undo(nil)
    let restored = try editor.workspaceRows()
    precondition(restored == [blank])

    editor.workspaceID = UUID().uuidString
    try editor.loadWorkspace([blank])
    editor.paste(nil)
    let other = try editor.workspaceRows()
    precondition(other.count == 1 && other[0].content == [header, .init(type: .text, text: plain)])
}
