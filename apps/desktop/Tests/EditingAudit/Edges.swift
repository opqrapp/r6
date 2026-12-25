import AppKit

// Without a seed use the reduced examples. With a seed vary the data around the same actions.
@MainActor func edges(seed: UInt64? = nil) throws -> Int {
    var random = EditRandom(state: seed ?? 0)
    func pick<T>(_ choices: [T]) -> T { seed == nil ? choices[0] : random.pick(choices) }
    var failures = 0
    func check(_ label: String, _ ok: Bool, _ detail: String) {
        print(ok ? "PASS" : "FAIL", label, detail)
        if !ok { failures += 1 }
    }
    func stored() throws -> String {
        let data = try view.fileData()
        try view.verifySaved(data)
        return try Outline(data: data).rows.map(\.text).joined(separator: "\n")
    }
    func selectBoth(_ first: NSRange, _ second: NSRange) {
        let ranges = [first, second]
        view.setSelectedRanges(ranges.map { NSValue(range: $0) }, affinity: .downstream, stillSelecting: false)
        precondition(view.selectedRanges.map(\.rangeValue) == ranges)
    }
    let a = pick(["A", "가", "한", "👩🏽‍💻", "🇰🇷"])
    let b = pick(["B", "나", "e\u{301}", "🐈", "두 글자"])
    let n = a.utf16.count
    let text = a + "\n" + b
    print("edges", seed.map(String.init) ?? "minimal", text.debugDescription)
    window.setContentSize(frame.size)
    try load(text)
    select(n, 1)
    view.insertNewline(nil)
    let afterReturn = view.selectedRange()
    type("한")
    let afterTyping = try stored()
    check("S1-return", afterReturn == NSRange(location: n + 1, length: 0) && afterTyping == a + "\n한" + b,
          "selection \(afterReturn) stored \(afterTyping.debugDescription)")

    try load(text)
    view.selectAll(nil)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let written = board.setString(text, forType: .string)
    let read = view.readSelection(from: board, type: .string)
    precondition(written && read)
    let afterPaste = view.selectedRange()
    type("한")
    let pasted = try stored()
    check("S1-paste", afterPaste == NSRange(location: text.utf16.count, length: 0) && pasted == text + "한",
          "selection \(afterPaste) stored \(pasted.debugDescription)")

    try load(text)
    select(n, 1)
    mark("ㅎ")
    type("\n")
    let committed = view.selectedRange()
    let unchanged = try stored()
    check("S1-marked", !view.hasMarkedText() && committed == NSRange(location: n + 1, length: 0)
          && unchanged.utf8.elementsEqual(text.utf8) && window.undoManager?.canUndo == false,
          "selection \(committed) stored \(unchanged.debugDescription)")

    try loadRows([(0, a), (1, b), (0, "CD")])
    view.collapseRow(nil)
    precondition(view.string == a + "\nCD")
    selectBoth(NSRange(location: 0, length: n + 1), NSRange(location: n + 2, length: 1))
    let backward = pick([true, false])
    if backward { view.deleteBackward(nil) } else { view.deleteForward(nil) }
    let folded = try stored()
    check("S2-protect", folded == text + "\nCD" && view.string == folded && window.undoManager?.canUndo == false,
          "backward \(backward) stored \(folded.debugDescription)")

    let source = a + "x" + b
    try load(source)
    selectBoth(NSRange(location: 0, length: n), NSRange(location: n + 1, length: b.utf16.count))
    let forward = pick([true, false])
    if forward { view.deleteForward(nil) } else { view.delete(nil) }
    let deleted = view.string
    view.undo(nil)
    let restored = try stored()
    let complete = restored == source && window.undoManager?.canUndo == false
    view.redo(nil)
    let redone = try stored()
    check("S3-undo", deleted == "x" && complete && redone == deleted,
          "forward \(forward) deleted \(deleted.debugDescription) undo \(restored.debugDescription)")

    try load(a + "\n" + b + "다")
    selectBoth(NSRange(location: n, length: 1), NSRange(location: text.utf16.count, length: 1))
    view.deleteBackward(nil)
    let afterDelete = view.selectedRange()
    type("한")
    let inserted = try stored()
    check("S4-selection", afterDelete == NSRange(location: (a + b).utf16.count, length: 0) && inserted == a + b + "한",
          "selection \(afterDelete) stored \(inserted.debugDescription)")

    try load(text)
    select(n)
    mark("가")
    view.deleteForward(nil)
    view.unmarkText()
    let marked = try stored()
    check("S5-marked", marked == a + "가" + b, "stored \(marked.debugDescription)")

    let width: CGFloat = pick([360, 380, 400])
    window.setContentSize(NSSize(width: 760, height: 360))
    try loadRows([(0, "가"), (0, ""), (0, "")])
    view.moveToEndOfDocument(nil)
    settle()
    window.setContentSize(NSSize(width: width, height: 360))
    settle()
    let centers = view.visibleRows().map { $0.handle.midY }
    let cursorY = caret().midY, anchorY = anchor().midY
    let hit = view.characterIndexForInsertion(at: NSPoint(x: 54, y: 78))
    check("S6-resize", centers == [48, 78, 108] && hit == 2 && cursorY == 108 && anchorY == 108,
          "width \(width) centers \(centers) middle hit \(hit) caret \(cursorY) anchor \(anchorY)")

    window.setContentSize(NSSize(width: width, height: 220))
    let count = pick([12, 16, 20, 40])
    try loadRows((0..<(count + 2)).map { (0, $0 < count ? "가\($0)" : "") })
    settle()
    // A first open and reloading into the same view exercise different TextKit layout paths.
    try view.load(view.fileData())
    settle()
    view.moveToEndOfDocument(nil)
    settle()
    let endY = caret().midY
    let aligned = abs(endY - anchor().midY) < 1
    view.moveUp(nil)
    settle()
    let indicator = caret()
    let visible = indicator.height > 0 && view.visibleRect.contains(NSPoint(x: indicator.midX, y: indicator.midY))
    check("S7-scroll", aligned && visible && view.selectedRange().location == view.string.utf16.count - 1
          && abs(indicator.midY - anchor().midY) < 1,
          "lines \(count + 2) viewport \(view.visibleRect) caret \(indicator) selection \(view.selectedRange())")

    window.setContentSize(frame.size)
    let depth = pick([11, 9, 10])
    try loadRows((0...depth).map { ($0, $0 == depth ? "" : "행\($0)") })
    view.moveToEndOfDocument(nil)
    settle()
    window.setContentSize(NSSize(width: width, height: frame.height))
    settle()
    let cursor = caret()
    let blankX = view.visibleRows().last?.first.minX ?? -1
    let narrow = view.visibleRows().allSatisfy {
        abs($0.first.minX - 51 - min(24 * CGFloat($0.depth), view.bounds.width - 210)) < 1
    }
    window.setContentSize(frame.size)
    settle()
    let wide = view.visibleRows().allSatisfy { abs($0.first.minX - 51 - 24 * CGFloat($0.depth)) < 1 }
    check("S8-indent", narrow && wide && cursor.height > 0 && abs(cursor.minX - blankX) < 1
          && abs(caret().minX - 51 - 24 * CGFloat(depth)) < 1 && window.undoManager?.canUndo == false,
          "depth \(depth) width \(width) caret \(cursor.minX) row \(blankX) widened \(caret().minX)")
    let before = try view.fileData()
    mark("ㅎ")
    window.setContentSize(NSSize(width: width, height: frame.height))
    settle()
    try view.verifySaved(before)
    let inputX = view.visibleRows().last?.first.minX ?? -1
    let composing = view.hasMarkedText() && abs(inputX - blankX) < 1 && abs(caret().minX - anchor().minX) < 1
    type("한")
    type("국")
    let result = try stored()
    check("S8-marked", composing && result.hasSuffix("\n한국") && result == view.string,
          "width \(width) row \(inputX) committed \(result.suffix(2))")
    return failures
}
