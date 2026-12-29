import AppKit

@MainActor
func checkEditorFonts(in editor: OutlineEditor) {
    let configured = AppSettings.editorFont
    defer { AppSettings.editorFont = configured }
    AppSettings.editorFont = EditorFont()
    for style in [RowStyle.normal, .quote, .numbered, .unchecked, .checked] {
        checkAppFont(editor.font(for: style), size: 18, hangul: "NanumSquareNeo-bRg")
    }
    checkAppFont(editor.font(for: .heading1), size: 32, hangul: "NanumSquareNeo-dEb")
    checkAppFont(editor.font(for: .heading2), size: 28, hangul: "NanumSquareNeo-dEb")
    checkAppFont(editor.font(for: .heading3), size: 25, hangul: "NanumSquareNeo-cBd")
    checkAppFont(editor.font(for: .heading4), size: 22, hangul: "NanumSquareNeo-cBd")
    checkAppFont(editor.font(for: .heading5), size: 20, hangul: "NanumSquareNeo-cBd")
    checkAppFont(editor.font(for: .heading6), size: 18, hangul: "NanumSquareNeo-cBd")
    precondition(editor.font(for: .code) == .monospacedSystemFont(ofSize: 16, weight: .regular))
    print("편집기 한글·영문·숫자·코드 글꼴 검사 통과")
}

@MainActor
func checkRowFormatting() throws {
    checkEditorFonts(in: editor)
    try checkLiveEditorFont()
    try checkTrailingParagraphBreak()
    try checkReusedFoldIDs()
    try checkFoldedOutdent()
    try checkFormattedCaseChanges()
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
    editor.stopMotion()
    editor.expandCompletely(nil)

    let storage = editor.textStorage!
    func font(at index: Int) -> NSFont? {
        storage.attribute(.font, at: editor.lines[index].start, effectiveRange: nil) as? NSFont
    }
    func color(at index: Int) -> NSColor? {
        storage.attribute(.foregroundColor, at: editor.lines[index].start, effectiveRange: nil) as? NSColor
    }
    precondition(font(at: 0) == editor.font(for: .heading1) && font(at: 1) == editor.rowFont)
    editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
    let visible = editor.visibleRows()
    guard let task = visible.first(where: { $0.controls.style == .unchecked }),
          let button = task.taskButton, let title = visible.first else {
        preconditionFailure("체크박스가 보이지 않음")
    }
    precondition(color(at: title.index) == .padoInk && color(at: task.index) == .padoInk)
    precondition(task.handle.midX == title.handle.midX && !task.handle.intersects(button))
    precondition(button.maxX < task.first.minX)
    let click = editor.convert(NSPoint(x: button.midX, y: button.midY), to: nil)
    let event = NSEvent.mouseEvent(with: .leftMouseDown, location: click, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                   clickCount: 1, pressure: 1)!
    let selection = editor.selectedRange()
    editor.mouseDown(with: event)
    precondition(editor.selectedRange() == selection && editor.outline.rows[5].style == .checked)
    precondition(color(at: task.index) == .secondaryLabelColor)
    precondition(storage.attribute(.strikethroughStyle, at: editor.lines[task.index].start, effectiveRange: nil) != nil)
    editor.undo(nil)
    precondition(color(at: task.index) == .padoInk)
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
    precondition(color(at: 1) == .padoInk && color(at: 2) == .padoInk)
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

@MainActor
private func checkFormattedCaseChanges() throws {
    let file = WorkspacePart(type: .file, assetID: "id", name: "file.txt")
    let rows = [
        WorkspaceRow(depth: 0, content: [.init(type: .style, style: .heading2), .init(type: .text, text: "title")]),
        WorkspaceRow(depth: 1, content: [.init(type: .style, style: .code, language: "swift"),
                                         .init(type: .text, text: "ß a\nß z"), file]),
        WorkspaceRow(depth: 0, content: [.init(type: .style, style: .checked), .init(type: .text, text: "done")])
    ]
    try editor.loadWorkspace(rows)
    editor.selectAll(nil)
    editor.uppercaseWord(nil)
    let changed = try editor.workspaceRows()
    precondition(changed.map(\.id) == rows.map(\.id) && changed.map(\.depth) == rows.map(\.depth))
    precondition(changed.map { $0.content.first } == rows.map { $0.content.first })
    precondition(changed[1].content.last == file)
    precondition(editor.string == "TITLE\nSS A\u{2028}SS Z\u{fffc}\nDONE")
    precondition(editor.selectedRange() == NSRange(location: 0, length: editor.string.utf16.count))
    editor.undo(nil)
    let original = try editor.workspaceRows()
    precondition(original == rows)
    let parts = [NSRange(location: 6, length: 1), NSRange(location: 10, length: 3)]
    editor.setSelectedRanges(parts.map(NSValue.init(range:)), affinity: .downstream, stillSelecting: false)
    editor.uppercaseWord(nil)
    precondition(editor.string == "title\nSS a\u{2028}SS Z\u{fffc}\ndone")
    precondition(editor.selectedRanges.map(\.rangeValue) == [NSRange(location: 6, length: 2), NSRange(location: 11, length: 4)])
    editor.undo(nil)
    precondition(editor.selectedRanges.map(\.rangeValue) == parts)
    editor.redo(nil)
    precondition(editor.string == "title\nSS a\u{2028}SS Z\u{fffc}\ndone")
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.focusInRow(nil)
    editor.selectAll(nil)
    editor.uppercaseWord(nil)
    precondition(editor.focusID != nil && editor.string == "TITLE\nSS A\u{2028}SS Z\u{fffc}")
}

@MainActor
private func checkFoldedOutdent() throws {
    let code = [WorkspacePart(type: .style, style: .code, language: "swift"),
                WorkspacePart(type: .text, text: "첫\n둘")]
    let rows = [
        WorkspaceRow(depth: 0, content: [.init(type: .style, style: .heading1), .init(type: .text, text: "제목")]),
        WorkspaceRow(depth: 1, content: code),
        WorkspaceRow(depth: 2, content: [.init(type: .file, assetID: "pdf", name: "안내.pdf")]),
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "다음")]),
        WorkspaceRow(depth: 1, content: code),
        WorkspaceRow(depth: 2, content: [.init(type: .image, assetID: "image", name: "그림.png")]),
        WorkspaceRow(depth: 1, content: [.init(type: .text, text: "형제")])
    ]
    try editor.loadWorkspace(rows)
    editor.collapseRow(nil)
    editor.outdentRow(nil)
    let unchanged = try editor.workspaceRows()
    precondition(unchanged == rows && window.undoManager?.canUndo == false)

    editor.setSelectedRange(NSRange(location: editor.lines[2].start, length: 0))
    editor.collapseRow(nil)
    editor.selectAll(nil)
    editor.outdentRow(nil)
    let moved = try editor.workspaceRows()
    precondition(moved.map(\.depth) == [0, 1, 2, 0, 0, 1, 0])
    precondition(moved.map(\.id) == rows.map(\.id) && moved.map(\.content) == rows.map(\.content))
    precondition(editor.lines.map(\.row) == [0, 3, 4, 6])
    editor.undo(nil)
    let restored = try editor.workspaceRows()
    precondition(restored == rows && editor.lines.map(\.row) == [0, 3, 4, 6])
}

@MainActor
private func checkReusedFoldIDs() throws {
    let heading = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "제목")])
    let child = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "자식")])
    try editor.loadWorkspace([heading, child])
    editor.collapseRow(nil)
    editor.toggleOutlineMode(nil)
    editor.duplicateRows(nil)
    precondition(editor.string == "제목\n제목")
    editor.undo(nil)
    editor.expandRow(nil)
    editor.redo(nil)
    precondition(editor.string == "제목\n자식\n제목")
    editor.undo(nil)

    // Both a new branch and a new grouping parent can reuse the abandoned copy's ID.
    editor.duplicateRows(nil)
    precondition(editor.string == "제목\n자식\n제목\n자식")
    editor.undo(nil)
    editor.copy(nil)
    editor.paste(nil)
    precondition(editor.string == "제목\n자식\n제목\n자식")
    editor.undo(nil)
    editor.groupRows(nil)
    precondition(editor.string == "\n제목\n자식")
}

@MainActor
private func checkTrailingParagraphBreak() throws {
    let quote = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .quote), .init(type: .text, text: "인용")])
    let code = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                               .init(type: .text, text: "x\n\ty")])
    let task = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .checked), .init(type: .text, text: "완료")])
    let child = WorkspaceRow(depth: 1, content: [.init(type: .file, assetID: "a", name: "첨부.pdf")])
    for next in [code, task] {
        let rows = [quote, next, child]
        for start in [0, 1] {
            try editor.loadWorkspace(rows)
            let range = NSRange(location: start, length: editor.lines[1].start - start)
            editor.setSelectedRange(range)
            let board = editor.editingPasteboard
            board.clearContents()
            precondition(board.setString("X\r\nY\r\n", forType: .string))
            editor.paste(nil)
            let updated = try editor.workspaceRows()
            precondition(updated.suffix(2) == [next, child])
            precondition(updated.count == 4 && editor.outline.rows[0].text == (start == 0 ? "X" : "인X"))
            precondition(editor.outline.rows[1].text == "Y" && editor.outline.rows[1].style == .normal)
            precondition(editor.selectedRange() == NSRange(location: editor.lines[2].start, length: 0))
            editor.undo(nil)
            let restored = try editor.workspaceRows()
            precondition(restored == rows && editor.selectedRange() == range)
        }
    }
}
