import AppKit

@MainActor func replaceEarlierRow() throws {
    for first in ["대한민국", "👩🏽‍💻"] {
        try load(first + "\n가")
        view.moveToEndOfDocument(nil)
        mark("다")
        type("X", replacing: NSRange(location: 0, length: first.utf16.count))
        try document("I1 replace", expected: "X\n가다")
    }
}

@MainActor func input() throws {
    try load("A\nB")
    select(2)
    view.setMarkedText("가", selectedRange: NSRange(location: 0, length: 0), replacementRange: here)
    view.deleteBackward(nil)
    try document("S5 backward", expected: "A가B")
    precondition(view.selectedRange() == NSRange(location: 1, length: 0))
    view.undo(nil)
    try document("S5 undo join", expected: "A\n가B")
    view.undo(nil)
    try document("S5 undo input", expected: "A\nB")
    view.redo(nil)
    view.redo(nil)
    try document("S5 redo", expected: "A가B")

    try load("A\nXYZ")
    select(1)
    mark("ㅎ")
    mark("가\r\n끝")
    view.deleteForward(nil)
    try document("S5 marked CRLF", expected: "A가\n끝XYZ")

    try loadRows([(0, "A"), (1, "보존"), (0, "B")])
    view.collapseRow(nil)
    select(1)
    mark("가")
    view.deleteForward(nil)
    try document("S5 reveal", expected: "A가\n보존\nB")

    let source = Data(#"{"version":1,"rows":[{"id":1,"parent":0,"text":"가"},{"id":2,"parent":0,"text":"나"},{"id":3,"parent":0,"text":"부모"},{"id":4,"parent":3,"text":""}]}"#.utf8)
    try view.load(source)
    select(0, 3)
    mark("ㅅ")
    settle(0.04)
    try view.verifySaved(source)
    let rows = view.visibleRows()
    precondition(view.hasMarkedText() && view.string == "ㅅ\n부모\n")
    precondition(rows.map(\.id) == [1, 3, 4] && rows.map(\.parent) == [false, true, false])
    precondition(rows[2].handle.midX == rows[1].handle.midX + 24)
    precondition(rows.allSatisfy { view.paintedHandle(for: $0) == $0.handle }, "I4 live handles")
    type("송")
    try document("I4 commit", expected: "송\n부모\n")
    view.undo(nil)
    try view.verifySaved(source)
    precondition(view.selectedRange() == NSRange(location: 0, length: 3))

    try replaceEarlierRow()
    try load("한\n회의")
    select(1)
    mark("글")
    type("會議", replacing: NSRange(location: 3, length: 2))
    try document("I2 redirect", expected: "한글\n會議")

    try load("A")
    select(1)
    mark("ㅅ")
    type("송\n끝")
    try document("I3 multiline", expected: "A송\n끝")
    view.undo(nil)
    try document("I3 undo", expected: "A")
    view.redo(nil)
    try document("I3 redo", expected: "A송\n끝")

    try load("앞가\n나뒤\n끝")
    select(1, 3)
    mark("ㅅ")
    type("송\r\n확정")
    try document("I3 selection", expected: "앞송\n확정뒤\n끝")
    precondition(view.selectedRange() == NSRange(location: 5, length: 0))
    view.undo(nil)
    try document("I3 restore selection", expected: "앞가\n나뒤\n끝")
    precondition(view.selectedRange() == NSRange(location: 1, length: 3))

    try load("가회의다")
    select(1, 2)
    mark("회의")
    view.finishComposition()
    try document("U1 commit", expected: "가회의다")
    precondition(window.undoManager?.canUndo == false)
    view.undo(nil)
    try document("U1 undo", expected: "가회의다")

    try load("가나다")
    select(1, 1)
    mark("송")
    view.insertNewline(nil)
    try document("U1 return", expected: "가송\n다")
    view.undo(nil)
    try document("U1 undo return", expected: "가송다")
    view.undo(nil)
    try document("U1 undo composition", expected: "가나다")
    precondition(view.selectedRange() == NSRange(location: 1, length: 1))

    try load("A\nB")
    select(0, 3)
    mark("ㄱ")
    mark("가")
    view.undo(nil)
    try document("U1 undo while marked", expected: "A\nB")

    try load("가나다\n라마바")
    view.setSelectedRanges([0, 4].map { NSValue(range: NSRange(location: $0, length: 1)) },
                           affinity: .downstream, stillSelecting: false)
    view.deleteBackward(nil)
    try document("U2 delete", expected: "나다\n마바")
    view.undo(nil)
    try document("U2 undo", expected: "가나다\n라마바")
    precondition(window.undoManager?.canUndo == false)
    view.redo(nil)
    try document("U2 redo", expected: "나다\n마바")

    try load("A\nB\nC")
    select(1)
    view.insertNewline(nil)
    try document("Q1 insert")
    view.moveToEndOfDocument(nil)
    view.undo(nil)
    view.redo(nil)
    try document("Q1 redo")
}

// A trailing empty row shares the preceding paragraph's TextKit fragment.
@MainActor func formattedInput() throws {
    for prefix in ["#", "[]", "[x]", "1.", ">"] {
        try load("일반")
        view.moveToEndOfDocument(nil)
        view.insertNewline(nil)
        type(prefix)
        type(" ")
        settle()
        guard let blank = view.visibleRows().last else { preconditionFailure("서식 행이 보이지 않음") }
        precondition(blank.first.width == 0 && abs(blank.first.minX - caret().minX) < 1)
        precondition(view.paintedHandle(for: blank) == blank.handle)
        precondition(abs(anchor().minX - caret().minX) < 1 && abs(anchor().minY - caret().minY) < 1)
        mark("ㅎ")
        mark("한")
        type("한")
        settle()
        guard let filled = view.visibleRows().last else { preconditionFailure("조합 확정 후 행이 보이지 않음") }
        precondition(blank.handle == filled.handle && view.paintedHandle(for: filled) == filled.handle)
        precondition(abs(anchor().minX - caret().minX) < 1 && abs(anchor().minY - caret().minY) < 1)
        try document("서식 행 입력 " + prefix, expected: "일반\n한")
    }
}

@MainActor func codeBlockInput() throws {
    try load("설명")
    view.moveToEndOfDocument(nil)
    view.insertNewline(nil)
    for _ in 0..<3 { type("`") }
    settle()
    func checkBlock(_ label: String) {
        let rows = view.visibleRows()
        guard rows.count == 2, let code = rows.last, code.controls.style == .code else {
            preconditionFailure("코드 블록의 개요 행이 나뉨")
        }
        let c = caret()
        print(label, "caret", c, "last", code.last, "paint", view.paintedHandle(for: code) == code.handle)
        precondition(abs(c.minX - anchor().minX) < 1 && abs(c.minY - anchor().minY) < 1)
        precondition(abs(c.minY - code.last.minY) < 1 && abs(c.minX - code.last.maxX) < 1)
        precondition(view.paintedHandle(for: code) == code.handle)
    }
    checkBlock("빈 코드")
    type("let text = 1")
    view.insertNewline(nil)
    view.insertNewline(nil)
    settle()
    checkBlock("코드 끝 빈 줄")
    mark("ㅎ")
    mark("한")
    type("한")
    settle()
    checkBlock("코드 안 조합 확정")
    let saved = try view.fileData()
    try view.load(saved)
    view.moveToEndOfDocument(nil)
    settle()
    checkBlock("코드 재열기")
    view.newRow(nil)
    settle()
    let rows = view.visibleRows()
    precondition(rows.count == 3 && rows[1].bottom < rows[2].first.minY)
    precondition(abs(caret().minX - rows[2].first.minX) < 1)

    let configured = AppSettings.editorFont
    defer { AppSettings.editorFont = configured }
    window.setContentSize(frame.size)
    select(view.lines[1].start)
    for size in [12, 24] {
        AppSettings.editorFont = EditorFont(size: size)
        settle(0.06)
        let resized = view.visibleRows()
        precondition(resized.count == 3 && view.selectedRange().location == view.lines[1].start)
        precondition(abs(resized[2].first.minY - resized[1].last.maxY - 14) < 0.5, "code to blank gap")
        precondition(abs(resized[2].first.height - (size == 12 ? 16 : 32)) < 0.5, "blank body height")
    }
}
