import AppKit

@MainActor
func checkMarkdownRows() throws {
    try checkBlankBeforeBlock()
    try checkParagraphReuse()
    let empty = try Outline().data()
    func enter(_ text: String) {
        for character in text { type(String(character)) }
    }
    func caret(_ position: Int) {
        editor.setSelectedRange(NSRange(location: position, length: 0))
    }
    func expect(_ text: String, _ styles: [RowStyle], line: UInt = #line) throws {
        let stored = try Outline(data: editor.fileData())
        precondition(stored.rows.map(\.style) == styles, "line \(line), rows \(stored.rows)")
        precondition(stored.rows.map(\.text).joined(separator: "\n") == text, "line \(line)")
    }

    let shortcuts: [(String, RowStyle)] = [
        ("#", .heading1), ("##", .heading2), ("###", .heading3),
        ("####", .heading4), ("#####", .heading5), ("######", .heading6),
        (">", .quote), ("1.", .numbered), ("[]", .unchecked), ("[ ]", .unchecked),
        ("[x]", .checked), ("[X]", .checked), ("-", .normal), ("+", .normal), ("*", .normal)
    ]
    for (prefix, style) in shortcuts {
        try editor.load(empty)
        enter(prefix)
        precondition(editor.string == prefix)
        type(" ")
        try expect("", [style])
        precondition(editor.string.isEmpty && editor.selectedRange().location == 0)
        editor.undo(nil)
        try expect(prefix + " ", [.normal])
        precondition(editor.selectedRange().location == prefix.utf16.count + 1)
        editor.redo(nil)
        type("회의")
        try expect("회의", [style])
        editor.undo(nil)
        try expect("", [style])
    }

    try editor.load(empty)
    enter("# ")
    mark("ㅎ")
    mark("한")
    type("한")
    editor.undo(nil)
    precondition(editor.string.isEmpty && editor.outline.rows[0].style == .heading1)
    editor.undo(nil)
    precondition(editor.string == "# " && editor.outline.rows[0].style == .normal)
    editor.redo(nil)
    editor.redo(nil)
    editor.insertNewline(nil)
    try expect("한\n", [.heading1, .normal])

    try editor.load(empty)
    enter("- [ ] 회의")
    editor.setSelectedRange(NSRange(location: 0, length: 2))
    editor.toggleTask(at: 0)
    precondition(editor.selectedRange() == NSRange(location: 0, length: 2))
    try expect("회의", [.checked])
    editor.undo(nil)
    try expect("회의", [.unchecked])
    editor.redo(nil)
    caret(2)
    editor.insertNewline(nil)
    try expect("회의\n", [.checked, .unchecked])
    editor.insertNewline(nil)
    try expect("회의\n", [.checked, .normal])
    editor.undo(nil)
    try expect("회의\n", [.checked, .unchecked])
    editor.deleteBackward(nil)
    try expect("회의\n", [.checked, .normal])
    editor.deleteBackward(nil)
    try expect("회의", [.checked])

    try editor.load(empty)
    type("전\n결정🗓️\n금요일")
    editor.insertTab(nil)
    let ids = editor.outline.rows.map(\.id)
    caret(2)
    editor.collapseRow(nil)
    enter("## ")
    precondition(editor.string == "전\n결정🗓️" && editor.selectedRange().location == 2)
    precondition(editor.outline.rows.map(\.id) == ids)
    try expect("전\n결정🗓️\n금요일", [.normal, .heading2, .normal])
    enter("1. ")
    editor.moveToEndOfLine(nil)
    editor.insertNewline(nil)
    try expect("전\n결정🗓️\n금요일\n", [.normal, .numbered, .normal, .numbered])
    editor.undo(nil)
    editor.expandRow(nil)
    editor.insertNewline(nil)
    try expect("전\n결정🗓️\n\n금요일", [.normal, .numbered, .normal, .normal])
    precondition(editor.outline.rows.map(\.depth) == [0, 0, 1, 1])
    editor.undo(nil)
    caret(2)
    editor.insertNewline(nil)
    try expect("전\n\n결정🗓️\n금요일", [.normal, .normal, .numbered, .normal])
    precondition(editor.outline.rows[2].id == ids[1])

    for literal in ["회의 # ", " # ", "####### ", "#제목 ", "2026. "] {
        try editor.load(empty)
        enter(literal)
        try expect(literal, [.normal])
    }
    try editor.load(empty)
    type("#")
    mark(" ")
    type(" ")
    try expect("# ", [.normal])
    editor.selectAll(nil)
    editor.editingPasteboard.clearContents()
    editor.editingPasteboard.setString("## 붙여넣기", forType: .string)
    editor.paste(nil)
    try expect("## 붙여넣기", [.normal])
    editor.setSelectedRange(NSRange(location: 2, length: 1))
    type(" ")
    try expect("## 붙여넣기", [.normal])
    print("마크다운 행 서식, 목록 이어쓰기, 조합·붙여넣기 보호와 실행 취소 통과")
}

@MainActor
private func checkParagraphReuse() throws {
    let file = WorkspacePart(type: .file, assetID: "pdf", name: "첨부.pdf")
    let rows = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞")]),
                WorkspaceRow(depth: 0, content: [.init(type: .text, text: "가")]),
                WorkspaceRow(depth: 0, content: [file])]
    try editor.loadWorkspace(rows)
    let storage = editor.textStorage!
    let selection = NSRange(location: 2, length: 1)
    editor.setSelectedRange(selection)
    mark("ㅎ")
    type("한")
    // A full storage replacement would discard both markers.
    let marker = NSAttributedString.Key("test.unchanged")
    for offset in [0, 4] {
        storage.addAttribute(marker, value: true, range: NSRange(location: offset, length: 1))
    }
    editor.undo(nil)
    precondition(editor.string == "앞\n가\n\u{fffc}" && editor.selectedRange() == selection)
    editor.redo(nil)
    precondition(editor.string == "앞\n한\n\u{fffc}")
    editor.changeStyle(.checked, at: 1)
    precondition(storage.attribute(.strikethroughStyle, at: 2, effectiveRange: nil) != nil)
    for offset in [0, 4] {
        precondition(storage.attribute(marker, at: offset, effectiveRange: nil) != nil)
    }
    precondition(storage.attribute(.attachment, at: 4, effectiveRange: nil) != nil)
    let saved = try editor.workspaceRows()
    precondition(saved.last == rows.last)

    // The same visible syllable can shift the next attachment by two UTF-16 units.
    for text in ["한", "한", "글"] {
        let tree = try editor.outline.copying()
        try tree.setText(text, at: 1)
        editor.replaceTree(tree, at: .init(tree.rows[1].id, text.utf16.count), name: "한글 교체")
        precondition(editor.string.utf8.elementsEqual("앞\n\(text)\n\u{fffc}".utf8))
        precondition(storage.attribute(.attachment, at: editor.lines[2].start, effectiveRange: nil) != nil)
    }
}

@MainActor
private func checkBlankBeforeBlock() throws {
    let first = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "앞")])
    let blank = WorkspaceRow(depth: 1, content: [])
    let child = WorkspaceRow(depth: 1, content: [.init(type: .text, text: "자식")])
    for style in [RowStyle.heading1, .numbered, .checked, .code] {
        let block = WorkspaceRow(depth: 0, content: [
            .init(type: .style, style: style, language: style == .code ? "swift" : nil),
            .init(type: .text, text: style == .code ? "\t값\n다음" : "본문")
        ])
        let source = [first, blank, block, child]
        try editor.loadWorkspace(source)
        editor.setSelectedRange(NSRange(location: editor.lines[2].start, length: 0))
        editor.collapseRow(nil)
        let start = NSRange(location: editor.lines[1].start, length: 0)
        editor.setSelectedRange(start)
        editor.deleteForward(nil)
        let result = try editor.workspaceRows()
        precondition(result == [first, block, child] && editor.lines[1].controls.collapsed)
        precondition(editor.selectedRange() == start)
        editor.undo(nil)
        let restored = try editor.workspaceRows()
        precondition(restored == source && editor.selectedRange() == start)
        editor.redo(nil)
        let repeated = try editor.workspaceRows()
        precondition(repeated == result)
    }

    try editor.loadWorkspace([first, child])
    editor.insertNewline(nil)
    precondition(editor.selectedRange().location == 1)
    editor.deleteBackward(nil)
    let rejoined = try editor.workspaceRows()
    precondition(rejoined == [first, child] && editor.selectedRange().location == 0)

    let title = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .heading1), .init(type: .text, text: "제목")])
    try editor.loadWorkspace([first, blank, title])
    editor.setSelectedRange(NSRange(location: editor.lines[2].start, length: 0))
    editor.deleteBackward(nil)
    precondition(editor.outline.rows.map(\.style) == [.normal, .normal, .normal])
    editor.deleteBackward(nil)
    let merged = try editor.workspaceRows()
    precondition(merged.map(\.id) == [first.id, title.id] && merged.map(\.depth) == [0, 0])

    let parent = WorkspaceRow(depth: 0, content: [])
    let branch = [parent, child, title]
    try editor.loadWorkspace(branch)
    editor.focusInRow(nil)
    editor.deleteForward(nil)
    let focused = try editor.workspaceRows()
    precondition(focused == branch && editor.focusID == editor.outline.rows[0].id)
    editor.focusOutRow(nil)
    editor.collapseRow(nil)
    editor.deleteForward(nil)
    let revealed = try editor.workspaceRows()
    precondition(revealed == branch && editor.lines.count == branch.count)
}
