import AppKit

private let sample = "가나다라마바사아자차카타파하"

// Preserve the order of the fixtures. The scroll offset inherited from the previous
// trial determines whether the bottom pixel of the caret is clipped (seed 707).
@MainActor private func startViewport(_ scenario: Int) throws {
    let size = NSSize(width: scenario == 2 || scenario == 4 ? 760 : 360, height: scenario == 2 ? 640 : 220)
    window.setContentSize(size)
    try load()
    settle(0.006)
    let data: [(Int, String)]
    switch scenario {
    case 0: data = (0..<14).map { (0, $0 == 13 ? "" : "행\($0)") }
    case 1: data = (0..<14).map { (0, $0 >= 12 ? "" : "행\($0)" + String(repeating: sample, count: $0 % 4)) }
    case 2: data = (0..<12).map { ($0, $0 == 11 ? "" : "행\($0)") }
    case 3: data = (0..<16).map { ($0 % 4 == 0 ? 0 : $0, $0 >= 13 ? "" : String(repeating: sample, count: $0 % 3)) }
    case 4: data = [(0, "가"), (1, "나"), (2, "다"), (3, ""), (2, ""), (1, "")]
    case 5: data = (0..<42).map { (0, $0 >= 39 ? "" : "행\($0)" + String(repeating: sample, count: $0 % 3)) }
    case 6: data = (0..<36).map { ($0 % 6 == 0 ? 0 : $0, $0 >= 34 ? "" : String(repeating: "테스트🧑🏽‍💻  가", count: $0 % 8)) }
    case 7: data = (0..<20).map { ($0, $0 == 19 ? "" : String(repeating: "여름 ", count: 28)) }
    case 8: data = [(0, "A"), (1, String(repeating: sample, count: 80)), (2, ""), (1, ""), (0, "")]
    case 9:
        data = (0..<15).map {
            ($0 == 0 ? 0 : 1, String(repeating: " ", count: 40 * ($0 % 4)) + String(repeating: "가", count: $0 % 2))
        }
    case 10:
        data = (0..<36).map {
            (
                $0 % 6 == 0 ? 0 : $0,
                String(repeating: "abc🤣", count: ($0 % 3) * 4) + String(repeating: "\t", count: $0 % 8)
            )
        }
    case 11: data = (0..<150).map { ($0 % 5 == 0 ? 0 : $0, $0 >= 147 ? "" : String(repeating: sample, count: $0 % 6)) }
    case 12: data = (0..<6).map { ($0, String(repeating: sample, count: $0 % 3)) }
    default: data = [(0, "A"), (1, "🇰🇷"), (1, "🐈"), (0, "e\u{301}"), (0, ""), (0, "")]
    }
    try loadRows(data)
    view.moveToEndOfDocument(nil)
    settle(0.009)
}

@MainActor private func performViewport(_ op: Character) throws {
    switch op {
    case "L": view.moveToBeginningOfLine(nil)
    case "R": view.moveToEndOfLine(nil)
    case "U": view.moveUp(nil)
    case "D": view.moveDown(nil)
    case "l": view.moveLeft(nil)
    case "r": view.moveRight(nil)
    case "T": view.insertTab(nil)
    case "O": view.insertBacktab(nil)
    case "u": view.moveRowUp(nil)
    case "d": view.moveRowDown(nil)
    case "N": view.insertNewline(nil)
    case "B": view.deleteBackward(nil)
    case "F": view.deleteForward(nil)
    case "Z": view.undo(nil)
    case "Y": view.redo(nil)
    case "X": view.moveToEndOfDocument(nil)
    case "A": view.moveToBeginningOfDocument(nil)
    case "e": type("👨‍👩‍👧‍👦")
    case "s": type(String(repeating: sample, count: 2))
    case "m": window.setContentSize(NSSize(width: 360, height: 220))
    case "h": window.setContentSize(NSSize(width: 450, height: 480))
    case "w": window.setContentSize(NSSize(width: 760, height: 640))
    case "t": window.setContentSize(NSSize(width: 360, height: 640))
    case "i":
        mark("ㅅ")
        mark("서")
        type("설")
    case "q":
        try view.load(view.fileData())
        view.moveToEndOfDocument(nil)
    case "b": view.deleteWordBackward(nil)
    case "f": view.deleteWordForward(nil)
    case "k": view.deleteToEndOfLine(nil)
    case "v": view.deleteToBeginningOfLine(nil)
    case "P": view.moveToBeginningOfParagraph(nil)
    case "Q": view.moveToEndOfParagraph(nil)
    case "C": view.collapseRow(nil)
    case "E": view.expandRow(nil)
    case "I": view.focusInRow(nil)
    case "H": view.goHome(nil)
    case "p": view.pageDown(nil)
    case "g": view.pageUp(nil)
    case "j": type("\n가\n나\n")
    case "W": type(String(repeating: " ", count: 32))
    case "V": type(String(repeating: "\t", count: 6))
    default: type(String(op))
    }
}

// Seed 909, trial 67. The last blank line gains its paragraph gap after reopening.
@MainActor func trailingCaretAfterReopen() throws {
    try startViewport(11)
    try performViewport("q")
    settle(0.001)
    view.insertNewline(nil)
    settle(0.025)
    let cursor = caret()
    let visible = view.visibleRect
    print("reopen + Return", "caret", cursor, "bottom", visible.maxY)
    precondition(view.selectedRange().location == view.string.utf16.count)
    precondition(cursor.height > 0 && cursor.minY >= visible.minY && cursor.maxY <= visible.maxY)
    precondition(abs(anchor().height - cursor.height) < 1)

    // Enlarging the window must not pull a reader back to the insertion point.
    let end = view.selectedRange()
    view.scroll(.zero)
    settle(0.025)
    window.setContentSize(frame.size)
    settle(0.025)
    precondition(view.selectedRange() == end && view.visibleRows().first?.index == 0)
}

// Redo restores the caret below a paragraph that now needs a vertical scrollbar.
@MainActor func caretAfterReflow() throws {
    try startViewport(2)
    window.setContentSize(NSSize(width: 450, height: 480))
    settle(0.01)
    type("나")
    view.moveUp(nil)
    view.moveUp(nil)
    type(String(repeating: sample, count: 2))
    view.moveToEndOfDocument(nil)
    settle(0.025)
    let end = view.selectedRange()
    let text = view.string
    view.undo(nil)
    settle(0.025)
    precondition(view.string != text)
    view.redo(nil)
    settle(0.025)
    let cursor = caret()
    print("redo after reflow", "caret", cursor, "bottom", view.visibleRect.maxY)
    precondition(view.string == text && view.selectedRange() == end)
    precondition(cursor.height > 0 && cursor.minY >= view.visibleRect.minY && cursor.maxY <= view.visibleRect.maxY)
}

// Shortened from 1729/76, 9223372036854775808/61 and 77771/78. Inspect the natural
// draw before scrolling or taking a snapshot can refresh the last visible row.
@MainActor func multilineHandles() throws {
    for (scenario, path) in [(6, "UCjBUj"), (5, "jsWjUENlhj"), (8, "gBHuFZk")] {
        try startViewport(scenario)
        for op in path {
            try performViewport(op)
            settle(0.001)
        }
        settle(0.025)
        let visible = view.visibleRect
        let rows = view.visibleRows().filter { visible.contains($0.handle) }
        let missing = rows.filter { view.paintedHandle(for: $0) != $0.handle }
        print("multiline", path, "visible", rows.count, "unpainted", missing.map(\.index))
        precondition(!rows.isEmpty && missing.isEmpty, path)
    }
}

@MainActor private func viewportObservations() -> Set<String> {
    let position = view.selectedRange().location
    let visible = view.visibleRect
    let cursor = caret()
    let input = anchor()
    let rows = view.visibleRows()
    guard position <= view.string.utf16.count else { return ["selection"] }
    let line = (view.string as NSString).substring(to: position).filter { $0 == "\n" }.count
    var found = Set<String>()
    if cursor.height == 0 { found.insert("hidden") }
    if abs(cursor.midY - input.midY) > 1 || abs(cursor.minX - input.minX) > 1 { found.insert("anchor") }
    if cursor.minY < visible.minY - 1 || cursor.maxY > visible.maxY + 1 { found.insert("outsideY") }
    if cursor.minX < visible.minX - 1 || cursor.minX > visible.maxX + 1 { found.insert("outsideX") }
    if let active = rows.first(where: { $0.index == line }) {
        if cursor.midY < active.first.minY || cursor.midY > active.last.maxY { found.insert("wrongLine") }
        if active.first.width == 0 && abs(cursor.minX - active.first.minX) > 1 { found.insert("blankX") }
    } else {
        found.insert("missing")
    }
    for row in rows {
        let indent = min(24 * CGFloat(row.depth), max(0, view.bounds.width - 210))
        if row.first.minX > visible.maxX - 1 { found.insert("invisibleText") }
        if abs(row.first.minX - 51 - indent) > 0.75 { found.insert("indent") }
        if visible.contains(row.handle) && view.paintedHandle(for: row) != row.handle { found.insert("paint") }
    }
    for (a, b) in zip(rows, rows.dropFirst()) {
        let delta = b.first.midY - a.last.midY
        if delta < 22 { found.insert("overlap") }
        if abs(delta - view.paragraphFonts.bodyRowHeight) > 0.75 { found.insert("spacing") }
        if a.index + 1 != b.index { found.insert("skip") }
    }
    return found
}

@MainActor func caretAfterViewportChanges() throws {
    let style = scroll.scrollerStyle
    defer {
        scroll.scrollerStyle = style
        window.setContentSize(frame.size)
    }

    func replay(_ scenario: Int, _ path: String) throws {
        try startViewport(scenario)
        for op in path {
            try performViewport(op)
            settle(0.001)
        }
    }
    func check(_ label: String) {
        settle(0.025)
        let issues = viewportObservations()
        print(label, "caret", caret(), "bottom", view.visibleRect.maxY, issues.sorted())
        precondition(issues.isEmpty, label)
    }

    // At 380pt, sixteen NanumSquare Neo syllables fit until the Latin letter is inserted.
    window.setContentSize(NSSize(width: 380, height: 220))
    try load()
    settle(0.01)
    // The first wrap now makes the document scrollable even in a tall window.
    try loadRows([(0, String(repeating: "가", count: 16))])
    view.moveToEndOfDocument(nil)
    view.moveLeft(nil)
    settle(0.01)
    let width = view.visibleRect.width
    type("a")
    check("first scrollbar")
    precondition(view.visibleRect.width < width && view.string.hasSuffix("a가"))

    // 161803399/43. Typing in the middle of a wrapped line introduces a scrollbar.
    try replay(1, "tbsUTi")
    check("reflow during input")

    // 161803399/81. The final empty line gains its paragraph gap after scrolling.
    try replay(11, "jljhq")
    check("reopen trailing blank")
    precondition(view.selectedRange().location == view.string.utf16.count)

    // 244948973/53. Undo must restore the bottom row's paint and its live caret.
    try replay(11, "BjjBtNw가")
    let before = try view.fileData()
    let position = view.selectedRange()
    try performViewport("j")
    settle(0.001)
    view.undo(nil)
    check("undo multiline input")
    try view.verifySaved(before)
    precondition(view.selectedRange() == position)

    // 27225/50. Undo after reopening a long document, then clear its
    // wrapped final word. The viewport used to jump into the first long row.
    try replay(8, "나jssqePZb")
    check("clear final word after undo")
    precondition(view.string.hasSuffix("\n가\n나\n") && view.selectedRange().location == view.string.utf16.count)

    // 20002/43 and 100000007/79. Joining the final two lines must redraw the row above.
    try replay(1, "CEDwUjF")
    check("delete final line break")
    try replay(9, "YUBUeOj가bWkTpHvpqCUNmjf")
    check("delete final line break while scrolled")

    // 2026122603/82. Reopening after a resize remeasures the wrapped final paragraph.
    try replay(12, "hujmq")
    check("reopen wrapped final paragraph")
    precondition(view.selectedRange().location == view.string.utf16.count)

    // 2026122604/64. Deleting a blank below a wrapped paragraph must finish layout.
    try replay(8, "l나DuB")
    check("delete blank below wrapped paragraph")
    let expected = "A\n" + String(repeating: sample, count: 80) + "\n\n나"
    precondition(view.string == expected)
    try view.verifySaved(view.fileData())

    // 812001/46. Shrinking the window left just the top of the caret visible.
    try replay(4, "UThtDrDpBXjuwHQ")
    let beforeShrink = view.selectedRange()
    try performViewport("m")
    check("shrink around blank row")
    precondition(view.selectedRange() == beforeShrink)

    // AppKit can hide the indicator before resize(withOldSuperviewSize:) runs.
    try performViewport("w")
    view.scroll(.zero)
    settle(0.025)
    guard let indicator = view.subviews.first(where: { $0 is NSTextInsertionIndicator && !$0.isHidden })
    else { preconditionFailure("missing caret before shrink") }
    precondition(indicator.frame.minY < 220 && indicator.frame.maxY > 220)
    do {
        indicator.isHidden = true
        defer { indicator.isHidden = false }
        try performViewport("m")
    }
    check("shrink with hidden indicator")
    precondition(view.selectedRange() == beforeShrink)

    // 927461/81. Reflow after forward delete moved the caret below the enlarged viewport.
    try replay(11, "elNCps가QZuUmjCt")
    let beforeDelete = view.selectedRange()
    precondition(view.string.hasSuffix("\n사아자차카타파하👨‍👩‍👧‍👦\n"))
    try performViewport("F")
    check("forward delete after resize")
    precondition(view.selectedRange() == beforeDelete && view.string.hasSuffix("\n아자차카타파하👨‍👩‍👧‍👦\n"))

    // 316227767/6. A single-character undo can leave the next row unpainted, too.
    scroll.scrollerStyle = .overlay
    try replay(6, "BjUWNiUFZ")
    check("undo character deletion")
}

// Count each confirmed defect once per trial, including missing or stale controls.
@MainActor func viewportStress(seed: UInt64) throws -> Int {
    let pool = Array("UUUDDNNTOudBBFZZYLRllrrsqeiXAX가나bfkvPQCCEIHHppggjjWVmmhtw")
    var random = EditRandom(state: seed)
    var counts = [String: Int]()
    var failed = 0
    for trial in 0..<84 {
        try autoreleasepool {
            let scenario = trial % 14
            let choices = pool + Array([2, 4].contains(scenario) ? "mtwhmtwh" : "mw")
            try startViewport(scenario)
            var path = ""
            var seen = Set<String>()
            for _ in 0..<25 {
                let op = random.pick(choices)
                path.append(op)
                try performViewport(op)
                settle(0.001)
                let fresh = viewportObservations().subtracting(seen)
                guard !fresh.isEmpty else { continue }
                settle(0.022)
                for issue in fresh.intersection(viewportObservations()).sorted() {
                    print("viewport", seed, "trial", trial, scenario, issue, path)
                    if issue == "outsideY" { print("clip", view.visibleRect, "caret", caret()) }
                    counts[issue, default: 0] += 1
                    seen.insert(issue)
                }
            }
            if !seen.isEmpty { failed += 1 }
        }
    }
    print("viewport", seed, "84 × 25 failed", failed, counts.sorted { $0.key < $1.key })
    return failed
}
