import AppKit

@MainActor
func checkCodeInput() throws {
    let blank = try Outline().data()
    func select(_ location: Int, _ length: Int = 0) {
        editor.setSelectedRange(NSRange(location: location, length: length))
    }
    func fence() {
        for _ in 0..<3 { type("`") }
    }
    func expect(_ source: String, line: UInt = #line) throws {
        let rows = try Outline(data: editor.fileData()).rows
        precondition(rows.count == 1 && rows[0].style == .code, "line \(line), \(rows)")
        precondition(rows[0].storedText == source && editor.string == source.codeLines, "line \(line), \(rows)")
    }

    try editor.load(blank)
    type("`")
    type("`")
    precondition(editor.string == "``" && editor.outline.rows[0].style == .normal)
    type("`")
    try expect("")
    editor.undo(nil)
    precondition(editor.string == "```" && editor.outline.rows[0].style == .normal)
    editor.redo(nil)
    type("#")
    type(" ")
    fence()
    try expect("# ```")
    editor.insertNewline(nil)
    editor.insertNewline(nil)
    try expect("# ```\n\n")
    editor.deleteBackward(nil)
    try expect("# ```\n")
    editor.insertTab(nil)
    type("let 이름 = 1")
    editor.insertLineBreak(nil)
    mark("ㅎ")
    mark("한")
    type("한")
    try expect("# ```\n\tlet 이름 = 1\n\t한")
    editor.insertBacktab(nil)
    try expect("# ```\n\tlet 이름 = 1\n한")
    editor.undo(nil)
    try expect("# ```\n\tlet 이름 = 1\n\t한")
    editor.newRow(nil)
    precondition(editor.outline.rows.map(\.style) == [.code, .normal])
    editor.undo(nil)

    try editor.load(blank)
    fence()
    type("A\r\nB\nC")
    try expect("A\nB\nC")
    select(0, 4)
    editor.insertTab(nil)
    try expect("\tA\n\tB\nC")
    precondition(editor.selectedRange() == NSRange(location: 1, length: 5))
    editor.insertBacktab(nil)
    try expect("A\nB\nC")
    precondition(editor.selectedRange() == NSRange(location: 0, length: 4))
    select(0)
    editor.deleteBackward(nil)
    precondition(editor.outline.rows.map(\.style) == [.normal, .normal, .normal])
    precondition(editor.string == "A\nB\nC")
    editor.undo(nil)
    try expect("A\nB\nC")

    try editor.load(blank)
    type("본문\n자식")
    editor.insertTab(nil)
    select(0)
    editor.collapseRow(nil)
    let ids = editor.outline.rows.map(\.id)
    fence()
    editor.insertNewline(nil)
    precondition(editor.string == "\u{2028}본문")
    precondition(editor.outline.rows.map(\.id) == ids && editor.outline.rows.map(\.depth) == [0, 1])
    editor.focusInRow(nil)
    editor.moveToEndOfLine(nil)
    editor.insertNewline(nil)
    precondition(editor.outline.rows.map(\.id) == ids && editor.focusID == ids[0])

    try editor.load(blank)
    type("전")
    editor.insertNewline(nil)
    fence()
    type("A\nB\nC")
    let blockID = editor.outline.rows[1].id
    select(1)
    editor.deleteForward(nil)
    precondition(editor.outline.rows.map(\.storedText) == ["전A", "B\nC"])
    precondition(editor.outline.rows[1].id == blockID && editor.selectedRange().location == 1)
    editor.undo(nil)
    precondition(editor.outline.rows.map(\.storedText) == ["전", "A\nB\nC"])

    try checkComposedCodeBoundaries()

    let source = [
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "전")]),
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "중간")]),
        WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                         .init(type: .text, text: "A\nB\nC")]),
        WorkspaceRow(depth: 1, content: [.init(type: .text, text: "자식")])
    ]
    try editor.loadWorkspace(source)
    select(1, 5)
    editor.insertNewline(nil)
    let afterBreak = try editor.workspaceRows()
    precondition(afterBreak.map(\.id) == [source[0].id, source[2].id, source[3].id])
    precondition(afterBreak.map(\.depth) == [0, 0, 1])
    precondition(editor.outline.rows.map(\.storedText) == ["전", "\nB\nC", "자식"])
    precondition(editor.outline.rows[1].language == "swift")
    precondition(editor.selectedRange() == NSRange(location: 2, length: 0))
    editor.undo(nil)
    let restored = try editor.workspaceRows()
    precondition(restored == source && editor.selectedRange() == NSRange(location: 1, length: 5))
    editor.editingPasteboard.clearContents()
    editor.editingPasteboard.setString("후\r\n🟠\r\n\t끝", forType: .string)
    editor.paste(nil)
    precondition(editor.outline.rows.map(\.storedText) == ["전후", "🟠\n\t끝\nB\nC", "자식"])
    precondition(editor.selectedRange() == NSRange(location: 8, length: 0))
    precondition(editor.outline.rows[1].language == "swift")
    editor.undo(nil)
    let original = try editor.workspaceRows()
    precondition(original == source)

    try editor.load(blank)
    type("a")
    fence()
    precondition(editor.outline.rows[0].style == .normal)
    try editor.load(blank)
    type("``")
    mark("`")
    type("`")
    precondition(editor.string == "```" && editor.outline.rows[0].style == .normal)
    print("코드 블록 변환, 여러 줄 입력·들여쓰기, 한글 조합, 서식 해제와 실행 취소 통과")
}

@MainActor
private func checkComposedCodeBoundaries() throws {
    let plain = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞")])
    let code = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                                .init(type: .text, text: "🟠\n나\n다")])
    let next = WorkspaceRow(depth: 0, content: code.content)
    for rows in [[plain, code], [code, plain], [code, next]] {
        try editor.loadWorkspace(rows)
        let boundary = NSRange(location: editor.lines[1].start - 1, length: 1)
        editor.setSelectedRange(boundary)
        type("한")
        let expected = try editor.workspaceRows()
        let cursor = editor.selectedRange()
        editor.undo(nil)
        mark("ㅎ")
        mark("하")
        type("한")
        let composed = try editor.workspaceRows()
        precondition(composed == expected && editor.selectedRange() == cursor)
        precondition(editor.string == editor.outline.rows.map(\.text).joined(separator: "\n"))
        editor.undo(nil)
        let restored = try editor.workspaceRows()
        precondition(restored == rows && editor.selectedRange() == boundary)
        editor.redo(nil)
        let repeated = try editor.workspaceRows()
        precondition(repeated == expected)
    }
}
