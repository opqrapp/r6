import AppKit

@MainActor func multiProbes(seed: UInt64?) throws -> Int {
    let board = view.editingPasteboard
    var random = EditRandom(state: seed ?? 0)
    func pick<T>(_ values: [T]) -> T { seed == nil ? values[0] : random.pick(values) }
    var failures = 0

    func selectParts(_ first: String, _ gap: String, _ second: String, _ suffix: String = "") {
        precondition(view.string.utf8.elementsEqual((first + gap + second + suffix).utf8))
        let ranges = [NSRange(location: 0, length: first.utf16.count),
                      NSRange(location: (first + gap).utf16.count, length: second.utf16.count)]
        view.setSelectedRanges(ranges.map { NSValue(range: $0) }, affinity: .downstream, stillSelecting: false)
        precondition(view.selectedRanges.map(\.rangeValue) == ranges)
    }
    func paste(_ text: String) throws {
        board.clearContents()
        guard board.setString(text, forType: .string) else { throw CocoaError(.fileWriteUnknown) }
        view.paste(nil)
    }
    func check(_ label: String, _ expected: String, noUndo: Bool = false) throws {
        let data = try view.fileData()
        try view.verifySaved(data)
        let stored = try Outline(data: data).rows.map(\.text).joined(separator: "\n")
        let undo = window.undoManager?.canUndo == true
        let ok = view.string.utf8.elementsEqual(expected.utf8) && stored.utf8.elementsEqual(expected.utf8)
            && (!noUndo || !undo)
        print(ok ? "PASS" : "FAIL", label, "expected", expected.debugDescription,
              "view", view.string.debugDescription, "stored", stored.debugDescription, "canUndo", undo)
        if !ok { failures += 1 }
    }

    let a = pick(["A", "가", "한", "👩🏽‍💻"])
    let b = pick(["B", "나", "🇰🇷", "두 글자"])
    let gap = pick(["x", "문", "사이", "e\u{301}"])
    let z = pick(["Z", "송", "字"])
    let emoji = pick(["🍎", "🙂", "🇰🇷", "👩🏽‍💻"])
    let pair = pick(["AB", "가나", "😀"])
    let line = pick(["X\nY", "하\n나", "1\n2\n3"])
    print("multi", seed.map(String.init) ?? "minimal", [a, b, gap, z, emoji, pair, line])

    // Shrinking the first range by one UTF-16 unit must not split the next emoji.
    try load(pair + gap + emoji + "\n" + emoji)
    selectParts(pair, gap, emoji + "\n", emoji)
    try paste("\n")
    try check("M1-paste-save", "\n" + gap + emoji)

    let source = a + gap + b
    try load(source)
    selectParts(a, gap, b)
    try paste(line)
    try check("M2-paste-text", line + gap)

    try load(source)
    selectParts(a, gap, b)
    try paste(z)
    view.undo(nil)
    try check("M3-paste-undo", source, noUndo: true)

    try load(a + b + "\nCD")
    selectParts(a, b, "\nC", "D")
    try paste(z)
    type("한")
    try check("M4-paste-caret", z + "한" + b + "D")

    try loadRows([(0, source), (1, "C"), (0, "D")])
    view.collapseRow(nil)
    selectParts(a, gap, b + "\n", "D")
    try paste(z)
    try check("M5-paste-fold", source + "\nC\nD", noUndo: true)

    let beginning = pick([true, false])
    func deleteLine() {
        if beginning { view.deleteToBeginningOfLine(nil) } else { view.deleteToEndOfLine(nil) }
    }
    print("multi delete to", beginning ? "beginning" : "end")
    try loadRows([(0, a), (1, b), (0, "CD")])
    view.collapseRow(nil)
    selectParts(a + "\n", "C", "D")
    deleteLine()
    try check("M6-delete-fold", a + "\n" + b + "\nCD", noUndo: true)

    try load(source)
    selectParts(a, gap, b)
    deleteLine()
    view.undo(nil)
    try check("M7-delete-undo", source, noUndo: true)

    try load(a + "\n" + b + "C")
    selectParts(a + "\n", b, "C")
    deleteLine()
    type("한")
    try check("M8-delete-caret", b + "한")

    // NSTextView preserves a secondary selection when Return acts at an insertion point.
    try load(a + gap)
    selectParts("", a, gap)
    view.insertNewline(nil)
    try paste(z)
    try check("M9-return-paste", "\n" + a + z)

    let original = a + "\n" + b + "C"
    try load(original)
    selectParts(a + "\n", b, "C")
    view.cut(nil)
    let copied = board.string(forType: .string)
    let cut = view.string
    let stored = try Outline(data: view.fileData()).rows.map(\.text).joined(separator: "\n")
    view.undo(nil)
    let restored = view.string
    let undone = restored.utf8.elementsEqual(original.utf8) && window.undoManager?.canUndo != true

    // A malformed secondary range must not overwrite the clipboard or delete the first one.
    try load("Ax🍎B")
    let invalid = [NSValue(range: NSRange(location: 0, length: 1)), NSValue(range: NSRange(location: 2, length: 1))]
    view.setSelectedRanges(invalid, affinity: .downstream, stillSelecting: false)
    if view.selectedRanges == invalid { view.cut(nil) }
    let protected = board.string(forType: .string) == copied && view.string == "Ax🍎B"
        && window.undoManager?.canUndo != true
    let ok = protected && undone && copied?.utf8.elementsEqual((a + "\nC").utf8) == true && cut.utf8.elementsEqual(b.utf8)
        && stored.utf8.elementsEqual(b.utf8)
    print(ok ? "PASS" : "FAIL", "M10-cut", "clipboard", copied.debugDescription,
          "view", cut.debugDescription, "stored", stored.debugDescription, "undo", restored.debugDescription, "protected", protected)
    if !ok { failures += 1 }
    return failures
}
