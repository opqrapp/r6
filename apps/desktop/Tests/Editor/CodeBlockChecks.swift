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
    print("코드 블록 화면 표시, 복사 버튼, 외부 줄바꿈과 접힌 가지 붙여넣기 통과")
}
