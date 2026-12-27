import AppKit

@MainActor func viewport() throws {
    // With the legacy scrollbar, the first three wrapped rows occupy seven visual lines.
    window.setContentSize(NSSize(width: 380, height: 220))
    settle()
    func start(wrapped: Bool) throws {
        try load()
        let rows = (1...12).map { i in "행\(i)" + String(repeating: "가나다라마바사아자차카타파하", count: wrapped ? i % 4 : 0) }
        type(rows.joined(separator: "\n") + "\n")
        settle()
        view.moveToBeginningOfDocument(nil)
        settle()
        for _ in 0..<7 {
            view.moveDown(nil)
            settle(0.035)
        }
        view.moveToEndOfLine(nil)
        settle()
    }
    @discardableResult func inspect(_ label: String, line number: Int) -> CGFloat {
        let line = (view.string as NSString).substring(to: view.selectedRange().location).filter { $0 == "\n" }.count
        let c = caret(), a = anchor(), viewport = view.visibleRect
        let rows = view.visibleRows()
        let ys = rows.filter { $0.index == line || $0.index == line + 1 }.map { $0.first.minY }
        print(label, "line", line + 1, "caret y", c.minY, "anchor y", a.minY,
              "viewport", viewport.minY, viewport.maxY, "line and next y", ys)
        precondition(line + 1 == number && rows.contains { $0.index == line }, label)
        precondition(c.height > 0 && c.minY >= viewport.minY - 1 && c.maxY <= viewport.maxY + 1, label)
        precondition(abs(c.minY - a.minY) < 1 && abs(c.minX - a.minX) < 1, label)
        precondition(zip(rows, rows.dropFirst()).allSatisfy { $0.handle.maxY <= $1.handle.minY }, label)
        return c.minY - viewport.minY
    }
    for wrapped in [false, true] {
        try start(wrapped: wrapped)
        let line = wrapped ? 4 : 8
        inspect("V1 before", line: line)
        view.insertNewline(nil)
        settle(0.4)
        let inserted = inspect("V1 after", line: line + 1)
        view.moveDown(nil)
        settle()
        view.moveUp(nil)
        settle()
        let returned = inspect("V1 arrows", line: line + 1)
        precondition(abs(returned - inserted) < 1, "V1")
        for _ in 0..<3 {
            view.insertNewline(nil)
            settle(0.03)
        }
        settle(0.35)
        inspect("V2 repeat", line: line + 4)
    }
    try start(wrapped: true)
    let before = inspect("V3 before", line: 4)
    view.moveRowDown(nil)
    settle(0.33)
    let down = inspect("V3 down", line: 5)
    precondition(down > before, "V3 down")
    view.moveRowUp(nil)
    settle(0.3)
    let up = inspect("V3 up", line: 4)
    precondition(abs(up - before) < 1, "V3 up")
    view.insertTab(nil)
    settle()
    view.insertBacktab(nil)
    settle()
    view.insertNewline(nil)
    settle(0.3)
    inspect("V4 return", line: 5)

    for deep in [false, true] {
        window.setContentSize(frame.size)
        try loadRows((0..<200).map { (deep ? $0 : 0, $0 < 198 ? "행\($0)" : "") })
        settle()
        view.moveToEndOfDocument(nil)
        settle()
        window.setContentSize(NSSize(width: 360, height: frame.height))
        settle()
        inspect("V5 resize", line: 200)
        window.setContentSize(NSSize(width: 360, height: 220))
        settle()
        inspect("V5 shrink height", line: 200)
    }

    let sample = "가나다라마바사아자차카타파하"
    try loadRows([(0, ""), (1, sample), (2, sample + sample), (3, "")] + Array(repeating: (0, "끝"), count: 8))
    view.insertNewline(nil)
    type("나")
    view.toggleOutlineMode(nil)
    view.insertBacktab(nil)
    view.toggleOutlineMode(nil)
    settle()
    inspect("V6 outdent past wrapped rows", line: 5)

    window.setContentSize(NSSize(width: 760, height: 220))
    try loadRows([(0, "가"), (1, "나"), (2, "다"), (3, ""), (2, ""), (1, "")])
    view.moveToEndOfDocument(nil)
    settle()
    view.toggleOutlineMode(nil)
    view.moveRowUp(nil)
    view.toggleOutlineMode(nil)
    view.deleteBackward(nil)
    settle()
    let centers = view.visibleRows().map { $0.handle.midY }
    print("V7 scrollbar disappears", centers)
    precondition(centers == [48, 78, 108, 138, 168])

    // Only the last blank hits the indent limit at 450pt. Its owner keeps the same indent.
    window.setContentSize(frame.size)
    try loadRows((0...11).map { ($0, $0 == 11 ? "" : "행\($0)") })
    view.moveToEndOfDocument(nil)
    settle()
    for size in [NSSize(width: 450, height: 480), frame.size] {
        window.setContentSize(size)
        settle()
        guard let last = view.visibleRows().last else { preconditionFailure("V8 missing blank") }
        let painted = view.paintedHandle(for: last)
        print("V8 blank after resize", last.first.minX, caret().minX, painted?.midX ?? -1)
        precondition(last.index == 11 && painted == last.handle && abs(caret().minX - last.first.minX) < 1)
    }
}

@MainActor func wrappedCaret() throws {
    window.setContentSize(NSSize(width: 360, height: 220))
    let text = String(repeating: "가나다라마바사아자차카타파하", count: 3)
    try load(text)
    view.moveToBeginningOfDocument(nil)
    view.moveToEndOfLine(nil)
    let boundary = view.selectedRange()
    precondition(boundary.length == 0 && boundary.location > 0 && boundary.location < text.utf16.count)

    func rect(_ range: NSRange) -> NSRect {
        var actual = here
        let screen = view.firstRect(forCharacterRange: range, actualRange: &actual)
        precondition(actual == range)
        return view.convert(window.convertFromScreen(screen), from: nil)
    }
    @discardableResult
    func checkAnchor() -> NSRect {
        settle(0.025)
        let cursor = caret()
        let selection = view.selectedRange()
        let input = rect(selection)
        precondition(view.selectedRange() == selection && cursor.height > 0)
        precondition(abs(input.midY - cursor.midY) < 1 && abs(input.minX - cursor.minX) < 1)
        return cursor
    }

    // The next character is on the second line even while the caret is on the first.
    let end = checkAnchor()
    let character = rect(NSRange(location: boundary.location, length: 1))
    precondition(character.width > 0 && character.minY > end.midY)
    view.setSelectedRange(boundary, affinity: .downstream, stillSelecting: false)
    let start = checkAnchor()
    precondition(view.selectedRange() == boundary && abs(start.midY - character.midY) < 1)
    print("soft wrap", boundary, "line end", end.origin, "line start", start.origin)

    view.setSelectedRange(boundary, affinity: .upstream, stillSelecting: false)
    mark("ㅅ")
    precondition(view.hasMarkedText())
    checkAnchor()
    type("설")
    checkAnchor()
    precondition(!view.hasMarkedText() && view.string == (text as NSString).replacingCharacters(in: boundary, with: "설"))
}

// A comment can still be drawn on the correct word while TextKit hit-tests the previous layout.
@MainActor func commentAfterTrailingDelete() throws {
    let style = scroll.scrollerStyle
    scroll.scrollerStyle = .legacy
    defer {
        view.setCommentHighlights([:])
        scroll.scrollerStyle = style
        window.setContentSize(frame.size)
    }
    window.setContentSize(NSSize(width: 360, height: 220))
    try view.loadWorkspace(["행", "", ""].map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: $0)]) })
    view.moveToEndOfDocument(nil)
    settle(0.01)
    view.moveUp(nil)
    type("행\n가\n나\n")
    settle(0.01)
    let target = view.outline.rows[3]
    let rowID = view.workspace!.ids[target.id]!
    let segment = CommentSegment.capture(rowID: rowID, text: target.text, range: NSRange(location: 0, length: 1))!
    view.setCommentHighlights(["question": CommentAnchor(segments: [segment])])
    settle(0.01)
    view.deleteForward(nil)
    settle(0.025)
    precondition(view.string == "행\n행\n가\n나\n")
    let row = view.visibleRows().first { $0.id == target.id }!
    let point = NSPoint(x: row.first.minX + row.first.width / 4, y: row.first.midY)
    precondition(view.paintedHandle(for: row) == row.handle)
    precondition(view.characterIndexForInsertion(at: point) == 6)
    precondition(view.commentHighlights.thread(at: point, in: view)?.id == "question")
    print("마지막 줄바꿈 삭제 후 댓글의 클릭 위치와 행 표시 검사 통과")
}
