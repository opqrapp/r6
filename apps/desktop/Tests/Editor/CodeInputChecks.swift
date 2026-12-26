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
    try checkFoldedCodeMerges()
    try checkDisjointCodeSelections()
    try checkDisjointCodeIndentation()
    try checkCodeReturnAcrossRows()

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
    try editor.loadWorkspace([plain, code])
    editor.setSelectedRange(NSRange(location: 1, length: 1))
    mark("ㅎ")
    type("\n")
    let unchanged = try editor.workspaceRows()
    precondition(unchanged == [plain, code] && editor.selectedRange() == NSRange(location: 2, length: 0))
    precondition(window.undoManager?.canUndo == false)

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

@MainActor
private func checkDisjointCodeSelections() throws {
    let source = [
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "전환")]),
        WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                         .init(type: .text, text: "A\nB\nC")]),
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "끝!")])
    ]
    try editor.loadWorkspace(source)
    func check(_ positions: [Int], paste: String? = nil, rows: [String], caret: Int, line: UInt = #line) throws {
        let ranges = positions.map { NSValue(range: NSRange(location: $0, length: 1)) }
        editor.setSelectedRanges(ranges, affinity: .downstream, stillSelecting: false)
        if let paste {
            editor.editingPasteboard.clearContents()
            editor.editingPasteboard.setString(paste, forType: .string)
            editor.paste(nil)
        } else {
            editor.deleteBackward(nil)
        }
        let result = try editor.workspaceRows()
        precondition(editor.outline.rows.map(\.storedText) == rows, "line \(line), \(result)")
        precondition(editor.selectedRange() == NSRange(location: caret, length: 0), "line \(line)")
        let block = result.count - 2
        precondition(result[block].id == source[1].id && editor.outline.rows[block].language == "swift")
        editor.undo(nil)
        let restored = try editor.workspaceRows()
        precondition(restored == source && editor.selectedRanges == ranges, "line \(line)")
    }

    try check([3, 5, 9], paste: "한\r\n\t🟠", rows: ["전환", "한\n\t🟠\n\nC", "!"], caret: 8)
    try check([2, 5], rows: ["전환A", "\nC", "끝!"], caret: 4)
    try check([2, 5], paste: "한\r\n\t🟠", rows: ["전환한", "\t🟠A\n\nC", "끝!"], caret: 7)
    try check([0, 2], paste: "첫\n둘", rows: ["첫", "둘환A", "B\nC", "끝!"], caret: 3)
}

@MainActor
private func checkFoldedCodeMerges() throws {
    let first = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code),
                                                 .init(type: .text, text: "첫\n끝")])
    let plain = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "일반")])
    let code = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                                .init(type: .text, text: "A\nB")])
    let child = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "자식")])
    let leaf = WorkspaceRow(depth: 2, content: [.init(type: .text, text: "손자")])
    for parent in [code, plain] {
        let source = [first, parent, child, leaf]
        try editor.loadWorkspace(source)
        let start = editor.lines[1].start
        editor.setSelectedRange(NSRange(location: start, length: 0))
        editor.collapseRow(nil)
        if parent == code {
            editor.setSelectedRange(NSRange(location: start - 1, length: 0))
            editor.deleteForward(nil)
        } else {
            editor.deleteBackward(nil)
        }
        let preserved = try editor.workspaceRows()
        precondition(preserved == source && editor.lines.count == source.count)
        precondition(window.undoManager?.canUndo == false)
    }

    // A partial join keeps the parent, so its folded branch need not open.
    try editor.loadWorkspace([plain, code, child, leaf])
    editor.setSelectedRange(NSRange(location: editor.lines[1].start, length: 0))
    editor.collapseRow(nil)
    editor.setSelectedRange(NSRange(location: 2, length: 0))
    editor.deleteForward(nil)
    let joined = try editor.workspaceRows()
    precondition(editor.string == "일반A\nB" && editor.lines[1].controls.collapsed)
    precondition(joined[1].id == code.id && joined.dropFirst(2) == [child, leaf])

    editor.undo(nil)
    precondition(editor.lines[1].controls.collapsed)
    editor.selectAll(nil)
    type("합친 제목")
    let merged = try editor.workspaceRows()
    precondition(editor.string == "합친 제목\n자식\n손자" && merged.dropFirst() == [child, leaf])
}

@MainActor
private func checkDisjointCodeIndentation() throws {
    let first = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞")])
    let code = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code, language: "swift"),
                                                .init(type: .text, text: "\tABCD\n\tKEEP\n\tXYZ")])
    let last = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "뒤")])
    let rows = [first, code, last]
    try editor.loadWorkspace(rows)
    func part(_ offset: Int, _ length: Int = 1) -> NSValue {
        NSValue(range: NSRange(location: editor.lines[1].start + offset, length: length))
    }
    let ranges = [part(1), part(3), part(13, 4)]
    editor.setSelectedRanges(ranges, affinity: .downstream, stillSelecting: false)
    editor.insertTab(nil)
    precondition(editor.outline.rows[1].storedText == "\t\tABCD\n\tKEEP\n\t\tXYZ")
    precondition(editor.selectedRanges == [part(2), part(4), part(15, 4)])
    editor.insertBacktab(nil)
    let restored = try editor.workspaceRows()
    precondition(restored == rows && editor.selectedRanges == ranges)
    editor.undo(nil)
    editor.undo(nil)
    precondition(editor.selectedRanges == ranges)

    editor.insertNewline(nil)
    precondition(editor.outline.rows[1].storedText == "\t\n\tBCD\n\tKEEP\n\tXYZ")
    editor.undo(nil)
    editor.setSelectedRanges([part(1, 0), part(3)], affinity: .downstream, stillSelecting: false)
    editor.insertLineBreak(nil)
    precondition(editor.outline.rows[1].storedText == "\t\n\tABCD\n\tKEEP\n\tXYZ")
    precondition(editor.selectedRanges == [part(3, 0), part(5)])
}
