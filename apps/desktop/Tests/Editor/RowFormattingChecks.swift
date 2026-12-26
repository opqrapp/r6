import AppKit

@MainActor
func checkRowFormatting() throws {
    let blank = try Outline().data()
    let rows: [(Int, RowStyle, String)] = [
        (0, .heading1, "준비물"), (0, .numbered, "라면"), (1, .numbered, "면"),
        (1, .numbered, "스프"), (0, .numbered, "물"), (0, .unchecked, "구매"),
        (0, .numbered, "조리"), (0, .quote, "시간을 지켜주세요.")
    ]
    let source = rows.map { depth, style, text in
        WorkspaceRow(depth: depth, content: [.init(type: .style, style: style), .init(type: .text, text: text)])
    }
    try checkFoldedParentPaste(Array(source[1...3]))
    try editor.loadWorkspace(source)
    precondition(editor.lines.map(\.controls.number) == [0, 1, 1, 2, 2, 0, 1, 0])
    editor.setSelectedRange(NSRange(location: editor.lines[1].start, length: 0))
    editor.collapseRow(nil)
    precondition(editor.lines.map(\.controls.number) == [0, 1, 2, 0, 1, 0])
    editor.setSelectedRange(NSRange(location: editor.lines[2].start, length: 0))
    editor.focusInRow(nil)
    precondition(editor.lines[0].controls.number == 2)
    editor.focusOutRow(nil)
    editor.expandCompletely(nil)

    let storage = editor.textStorage!
    func font(at index: Int) -> NSFont? {
        storage.attribute(.font, at: editor.lines[index].start, effectiveRange: nil) as? NSFont
    }
    precondition(font(at: 0) == editor.font(for: .heading1) && font(at: 1) == editor.rowFont)
    editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
    let visible = editor.visibleRows()
    guard let task = visible.first(where: { $0.controls.style == .unchecked }),
          let button = task.taskButton, let title = visible.first else {
        preconditionFailure("체크박스가 보이지 않음")
    }
    precondition(task.handle.midX == title.handle.midX && !task.handle.intersects(button))
    precondition(button.maxX < task.first.minX)
    let click = editor.convert(NSPoint(x: button.midX, y: button.midY), to: nil)
    let event = NSEvent.mouseEvent(with: .leftMouseDown, location: click, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                   clickCount: 1, pressure: 1)!
    let selection = editor.selectedRange()
    editor.mouseDown(with: event)
    precondition(editor.selectedRange() == selection && editor.outline.rows[5].style == .checked)
    precondition(storage.attribute(.strikethroughStyle, at: editor.lines[task.index].start, effectiveRange: nil) != nil)
    editor.undo(nil)
    let restored = try editor.workspaceRows()
    precondition(restored == source)

    editor.selectAll(nil)
    editor.copy(nil)
    try editor.load(blank)
    editor.paste(nil)
    precondition(editor.outline.rows.map(\.style) == rows.map { $0.1 })
    precondition(editor.outline.rows.map(\.depth) == rows.map { $0.0 })
    let saved = try editor.fileData()
    try editor.verifySaved(saved)
    let mismatch = try Outline(data: saved)
    try mismatch.setStyle(.heading2, at: 0)
    do {
        try editor.verifySaved(mismatch.data())
        preconditionFailure("저장 검증에서 서식 차이를 허용함")
    } catch CocoaError.fileWriteUnknown {}
    editor.setSelectedRange(NSRange(location: editor.lines[1].start, length: 0))
    editor.toggleOutlineMode(nil)
    editor.copy(nil)
    editor.paste(nil)
    precondition(editor.outline.rows.count == rows.count + 3)
    precondition(editor.lines.map(\.controls.number) == [0, 1, 1, 2, 2, 1, 2, 3, 0, 1, 0])
    editor.undo(nil)
    try editor.verifySaved(saved)

    try editor.load(blank)
    type("일반")
    editor.insertNewline(nil)
    type("##")
    type(" ")
    mark("ㅎ")
    mark("한")
    type("한")
    precondition(font(at: 1) == editor.font(for: .heading2))
    editor.insertNewline(nil)
    type("본문")
    precondition(font(at: 2) == editor.rowFont && editor.string == "일반\n한\n본문")
    print("제목·체크박스 표시, 같은 부모의 연속 번호, 행 복사와 서식 검증 통과")
}

@MainActor
private func checkFoldedParentPaste(_ branch: [WorkspaceRow]) throws {
    try editor.loadWorkspace(branch)
    editor.collapseRow(nil)
    precondition(editor.lines.count == 1)
    editor.selectAll(nil)
    let board = editor.editingPasteboard
    board.clearContents()
    precondition(board.setString("새 부모\n다음 행", forType: .string))
    editor.paste(nil)
    let unchanged = try editor.workspaceRows()
    precondition(unchanged == branch && editor.lines.count == branch.count)
    precondition(window.undoManager?.canUndo == false)

    editor.collapseRow(nil)
    editor.selectAll(nil)
    board.clearContents()
    precondition(board.setString("제목만 변경", forType: .string))
    editor.paste(nil)
    let renamed = try editor.workspaceRows()
    precondition(editor.lines.count == 1 && renamed[0].content.last?.text == "제목만 변경")
    precondition(renamed.dropFirst() == branch.dropFirst())
}
