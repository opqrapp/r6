import AppKit

@MainActor
func checkMarkdownRows() throws {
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
