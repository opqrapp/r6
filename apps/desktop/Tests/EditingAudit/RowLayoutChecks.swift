import AppKit

@MainActor private func geometry(_ label: String, depths: [Int]) throws {
    settle()
    let depth = try Outline(data: view.fileData()).rows.map(\.depth)
    let rows = view.visibleRows()
    let expected = depths.map { 51 + 24 * CGFloat($0) }
    let c = caret(), a = anchor()
    print(label, "expected x", expected, "actual x", rows.map { Int($0.first.minX) },
          "caret", c.origin, "anchor", a.origin)
    precondition(depth == depths && rows.map(\.depth) == depths, label)
    precondition(zip(rows, expected).allSatisfy { abs($0.first.minX - $1) < 0.5 }, label)
    precondition(c.height > 0 && abs(c.minX - a.minX) < 1 && abs(c.minY - a.minY) < 1, label)
    if view.string.hasSuffix("\n"), view.selectedRange().location == view.string.utf16.count {
        precondition(abs(c.minX - expected.last!) < 0.5, label)
    }
}

@MainActor func levels() throws {
    try load()
    type("부모")
    view.insertNewline(nil)
    view.insertTab(nil)
    try geometry("E1 before", depths: [0, 1])
    view.moveUp(nil)
    view.moveToEndOfLine(nil)
    view.insertNewline(nil)
    view.deleteBackward(nil)
    view.moveDown(nil)
    try geometry("E1 after", depths: [0, 1])
    type("자식")
    try geometry("E1 typed", depths: [0, 1])
    view.undo(nil)
    view.moveUp(nil)
    view.collapseRow(nil)
    view.expandRow(nil)
    view.moveToEndOfDocument(nil)
    try geometry("E1 expanded", depths: [0, 1])
    try view.load(view.fileData())
    view.moveToEndOfDocument(nil)
    try geometry("E1 empty reopened", depths: [0, 1])
    type("자식")
    try geometry("E1 typed after reopen", depths: [0, 1])
    try view.load(view.fileData())
    try geometry("E1 reopened", depths: [0, 1])

    try load()
    type("가")
    view.insertNewline(nil)
    view.insertTab(nil)
    type("나")
    view.insertNewline(nil)
    view.insertBacktab(nil)
    view.moveUp(nil)
    view.moveToEndOfLine(nil)
    try geometry("E3 child", depths: [0, 1, 0])
    view.insertNewline(nil)
    view.deleteBackward(nil)
    view.moveDown(nil)
    try geometry("E1 root", depths: [0, 1, 0])

    try load()
    type("가")
    view.insertNewline(nil)
    view.insertTab(nil)
    type("나")
    view.moveToBeginningOfDocument(nil)
    type("다")
    try geometry("E2 prefix", depths: [0, 1])
}

@MainActor func paintedRows() throws {
    let example = [(0, "오호"), (1, "텍스트를 입력"), (1, "했는데"), (1, "그럼에도"),
                   (0, "불구하고"), (5, ""), (0, "오... 이제"), (0, "오"), (8, "")]
    try loadRows(example)
    view.moveToEndOfDocument(nil)
    view.insertNewline(nil)
    view.insertBacktab(nil)
    settle()

    func check(_ label: String) {
        settle(0.04)
        let layout = view.visibleRows()
        precondition(layout.count == 10, label)
        let last = layout.last!
        let painted = view.paintedHandle(for: last)?.midY ?? -1
        print(label, "last bullet y", painted, "layout y", last.handle.midY)
        precondition(layout.allSatisfy { view.paintedHandle(for: $0) == $0.handle }, label)
        if view.selectedRange().location == view.string.utf16.count {
            precondition(abs(caret().midY - painted) < 1, label)
        }
    }
    check("P1 empty")
    for text in ["ㅇ", "오"] {
        let marked = NSAttributedString(string: text, attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue])
        view.setMarkedText(marked, selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
        precondition(view.hasMarkedText() && view.string.hasSuffix(text))
        check("P1 " + text)
    }
    type("오")
    check("P1 committed")
    view.deleteBackward(nil)
    check("P1 deleted")
    type("오")
    check("P1 direct")

    let position = (view.string as NSString).range(of: "입력").location
    select(position)
    let before = view.visibleRows()[2].handle.midY
    type(String(repeating: "가", count: 60))
    check("P2 wrapped")
    precondition(view.visibleRows()[2].handle.midY > before)
    select(position, 60)
    view.deleteBackward(nil)
    check("P2 restored")
    precondition(view.visibleRows()[2].handle.midY == before)
}

@MainActor func adjacentBlanks() throws {
    try load()
    type("dh")
    view.insertNewline(nil)
    view.insertTab(nil)
    type("다시한번")
    view.insertNewline(nil)
    view.insertTab(nil)
    type("바이크처럼")
    view.insertNewline(nil)
    type("멋지게")
    view.insertNewline(nil)
    view.insertBacktab(nil)
    settle()
    view.insertNewline(nil)
    // Both blanks share one TextKit fragment, but slide as independent rows.
    let surfaces = view.layer?.sublayers?.filter { $0.name == "r6.rows" } ?? []
    if view.motionEnabled {
        precondition(surfaces.count == 1, "P3 motion surfaces")
        let layers = surfaces[0].sublayers ?? []
        let names = (layers + layers.flatMap { $0.sublayers ?? [] }).compactMap(\.name).sorted()
        precondition(names == view.visibleRows().map { "row.\($0.id)" }.sorted(), "P3 duplicate sprites")
    } else {
        precondition(surfaces.isEmpty)
    }
    settle(0.025)
    view.moveUp(nil) // Cancel the second Return while it is still moving.
    type("머")
    view.deleteBackward(nil)
    settle(0.025)

    let saved = try view.fileData()
    precondition(view.layer?.sublayers?.contains { $0.name == "r6.rows" } != true, "P3 interrupted motion")
    let rows = view.visibleRows()
    precondition(rows.map(\.depth) == [0, 1, 2, 2, 1, 1] && view.string.hasSuffix("\n\n"))
    precondition(rows.allSatisfy { view.paintedHandle(for: $0) == $0.handle }, "P3 live handles")
    let expected = rows.suffix(2).map { $0.handle.midY }
    let strip = CGRect(x: rows[4].handle.midX - 6, y: expected[0] - 12, width: 12, height: 54).integral
    let image = view.bitmapImageRepForCachingDisplay(in: strip)!
    view.cacheDisplay(in: strip, to: image)
    let scale = CGFloat(image.pixelsWide) / strip.width
    // Scan the left side of each bullet against the adjacent background in either appearance.
    let ink = (0..<image.pixelsHigh).map { y in
        let background = image.colorAt(x: 0, y: y)!.brightnessComponent
        return abs(image.colorAt(x: Int(4 * scale), y: y)!.brightnessComponent - background) > 0.08
    }
    let marks = ink.split(separator: false)
    let centers = marks.map { strip.minY + CGFloat($0.startIndex + $0.endIndex) / (2 * scale) }
    print("P3 adjacent blanks", "layout", expected, "pixels", centers)
    precondition(centers.count == 2 && centers[1] - centers[0] >= 22, "P3 overlapping bullets")
    precondition(marks.allSatisfy { CGFloat($0.count) <= 11 * scale }, "P3 merged bullets")
    precondition(zip(expected, centers).allSatisfy { abs($0 - $1) < 1 }, "P3 stale bullets")
    precondition(abs(caret().midY - centers[0]) < 1 && abs(anchor().midY - centers[0]) < 1)
    view.moveDown(nil)
    settle(0.03)
    precondition(abs(caret().midY - centers[1]) < 1 && abs(anchor().midY - centers[1]) < 1)
    view.moveUp(nil)
    view.moveUp(nil)
    view.moveToEndOfLine(nil)
    type("xy")
    view.deleteBackward(nil)
    settle(0.03)
    let pair = view.visibleRows().suffix(2)
    precondition(pair.first!.handle.maxY <= pair.last!.handle.minY, "P3 edit above blanks")
    view.undo(nil)
    view.undo(nil)
    try view.verifySaved(saved)
}

@MainActor func unchangedBlankSuffix() throws {
    try load("\n\n\n")
    select(1)
    view.moveRowUp(nil)
    settle(0.35)
    precondition(view.layer?.sublayers?.contains { $0.name == "r6.rows" } != true, "P4 finished motion")
    let rows = view.visibleRows()
    precondition(rows.count == 4 && view.selectedRange() == NSRange(location: 0, length: 0))
    precondition(rows[2].last.maxY <= rows[3].first.minY)
    print("P4 sibling swap", rows.map { $0.first.midY })
}

@MainActor func deleteNearDocumentEnd() throws {
    try load(String(repeating: "한글\n", count: 98) + "\n")
    view.scrollRangeToVisible(NSRange(location: view.string.utf16.count, length: 0))
    settle(0.06)
    let bottom = view.visibleRows().suffix(2)
    let height = view.paragraphFonts.bodyRowHeight
    precondition(bottom.count == 2 && bottom.last!.handle.midY - bottom.first!.handle.midY == height,
                 "P5 initial scroll")
    select(97 * 3 + 1)
    settle(0.04)
    let before = view.visibleRect.minY
    let position = caret().midY
    type("x")
    settle(0.04)
    view.deleteBackward(nil)
    settle(0.04)
    print("P5 bottom scroll", before, view.visibleRect.minY)
    precondition(before > 0 && abs(view.visibleRect.minY - before) < 1, "P5 scroll jump")
    precondition(caret().midY == position && abs(anchor().midY - position) < 1)
}

@MainActor func indentBlanks() throws {
    try load()
    for word in ["dh", "다시한번", "바이크처럼"] {
        type(word)
        view.insertNewline(nil)
        view.insertTab(nil)
    }
    for _ in 0..<2 {
        view.insertNewline(nil)
        view.insertBacktab(nil)
    }
    settle()
    let top = view.visibleRows()[2].handle.midY
    let expected = (1...3).map { top + CGFloat($0) * view.paragraphFonts.bodyRowHeight }
    func check(_ i: Int, _ depth: Int) {
        settle(0.04)
        let rows = view.visibleRows()
        var current = [0, 1, 2, 3, 2, 1]
        current[i] = depth
        let ys = rows.suffix(3).map { $0.handle.midY }
        print("P6 blank indent", rows.map(\.depth), ys, "caret", caret().midY)
        precondition(rows.map(\.depth) == current)
        precondition(ys == expected, "P6 blank spacing")
        precondition(rows.suffix(3).allSatisfy { view.paintedHandle(for: $0) == $0.handle }, "P6 blank paint")
        let y = rows[i].handle.midY
        precondition(abs(caret().midY - y) < 1 && abs(anchor().midY - y) < 1, "P6 blank caret")
    }
    for _ in 0..<2 {
        view.moveToEndOfDocument(nil)
        view.insertTab(nil)
        check(5, 2)
        view.insertBacktab(nil)
        check(5, 1)
        view.moveUp(nil)
        check(4, 2)
        view.insertTab(nil)
        check(4, 3)
        view.insertBacktab(nil)
        check(4, 2)
        view.moveUp(nil)
        view.insertBacktab(nil)
        check(3, 2)
        view.insertTab(nil)
        check(3, 3)
    }
    settle()
    check(3, 3)
}

@MainActor func scaledRowHeights() throws {
    let configured = AppSettings.editorFont
    defer { AppSettings.editorFont = configured }
    window.setContentSize(frame.size)
    try load(String(repeating: "한글 ", count: 36) + "\n가\n나\n")
    view.moveToEndOfDocument(nil)
    let samples: [(Int, CGFloat, CGFloat)] = [(12, 16, 22), (24, 32, 40), (18, 24, 30)]
    for (size, lineHeight, rowHeight) in samples {
        AppSettings.editorFont = EditorFont(size: size)
        settle(0.06)
        let rows = view.visibleRows()
        guard rows.count == 4, let parts = rows[0].fragment?.textLineFragments, parts.count >= 2 else {
            preconditionFailure("P7 wrapped body and trailing blank")
        }
        let step = parts[1].typographicBounds.midY - parts[0].typographicBounds.midY
        precondition(abs(step - lineHeight) < 0.5, "P7 wrapped line spacing")
        for (a, b) in zip(rows, rows.dropFirst()) {
            precondition(abs(b.first.midY - a.last.midY - rowHeight) < 0.5, "P7 row spacing")
            precondition(a.handle.maxY <= b.handle.minY && abs(a.bottom - b.top) < 0.5, "P7 row bounds")
        }
        precondition(abs(caret().midY - rows[3].handle.midY) < 1 && abs(anchor().midY - caret().midY) < 1)
    }
}
