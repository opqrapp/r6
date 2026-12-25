import AppKit

@MainActor func inputProbes(seed: UInt64?) throws -> Int {
    var random = EditRandom(state: seed ?? 0)
    func pick<T>(_ choices: [T]) -> T { seed == nil ? choices[0] : random.pick(choices) }
    let a = pick(["A", "한", "한", "👩🏽‍💻", "e\u{301}"])
    let next = pick(["BC", "다라", "ABCD"])
    let markEnd = pick(["나", "끝", "🇰🇷"])
    let start = a.utf16.count
    var failures = 0
    func check(_ label: String, _ expected: String, converted: Bool = true) throws {
        let data = try view.fileData()
        try view.verifySaved(data)
        let stored = try Outline(data: data).rows.map(\.text).joined(separator: "\n")
        let ok = converted && !view.hasMarkedText() && stored.utf8.elementsEqual(expected.utf8)
            && view.string.utf8.elementsEqual(expected.utf8)
        print(ok ? "PASS" : "FAIL", label, "expected", expected.debugDescription,
              "view", view.string.debugDescription, "stored", stored.debugDescription, "selection", view.selectedRange())
        if !ok { failures += 1 }
    }

    // The replacement addresses the displayed string, before CRLF becomes LF.
    for fold in [false, true] {
        if fold {
            try loadRows([(0, a), (0, "P"), (2, "H"), (0, next)])
            select(start + 1)
            view.collapseRow(nil)
        } else {
            try load(a + "\n" + next)
        }
        select(start)
        mark("ㄱ")
        mark("가\r\n" + markEnd)
        let prefix = a + "가\r\n" + markEnd + (fold ? "\nP" : "\n")
        precondition(view.hasMarkedText() && view.string.hasPrefix(prefix))
        type("X", replacing: NSRange(location: prefix.utf16.count, length: 1))
        let tail = fold ? "P\nH\n" + next : "X" + next.dropFirst()
        try check(fold ? "I5-fold" : "I5-replace", a + "가\n" + markEnd + "\n" + tail)
    }

    try load(a + "\n" + next)
    select(start)
    mark("가")
    view.deleteWordForward(nil)
    view.finishComposition()
    try check("I6-word", a + "가")

    for afterBreak in [true, false] {
        try load(a)
        select(start)
        mark("ㄱ")
        let cursor = NSRange(location: afterBreak ? 2 : 1, length: 0)
        view.setMarkedText("가\n" + markEnd, selectedRange: cursor, replacementRange: here)
        precondition(view.hasMarkedText() && view.selectedRange().location == start + cursor.location)
        view.deleteBackward(nil)
        view.finishComposition()
        if afterBreak {
            try check("I7-break", a + "가" + markEnd)
        } else {
            type("!")
            try check("I8-caret", a + "!\n" + markEnd)
        }
    }

    let source = pick(["ß\nb", "Straße\n끝", "a\nbß"])
    try load(source)
    view.selectAll(nil)
    view.uppercaseWord(nil)
    let selection = view.selectedRange()
    let converted = view.string.utf8.elementsEqual(source.uppercased().utf8)
        && selection == NSRange(location: 0, length: view.string.utf16.count)
    print("case", source.debugDescription, "converted", view.string.debugDescription, "selected", selection)
    type("!")
    try check("C1-uppercase", "!", converted: converted)
    return failures
}
