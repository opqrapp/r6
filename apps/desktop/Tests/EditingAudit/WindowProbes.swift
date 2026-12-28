import AppKit

@MainActor func windowProbes(seed: UInt64?) throws -> Int {
    var random = EditRandom(state: seed ?? 0)
    func pick<T>(_ choices: [T]) -> T { seed == nil ? choices[0] : random.pick(choices) }
    let small = NSSize(width: 360, height: 220)
    let sample = "가나다라마바사아자차카타파하"
    var failures = 0
    defer { window.setContentSize(frame.size) }

    func start(_ data: [(Int, String)]) throws {
        window.setContentSize(small)
        try load()
        settle(0.02)
        try loadRows(data)
        view.moveToEndOfDocument(nil)
        settle(0.05)
    }
    @discardableResult
    func check(_ label: String, _ expected: NSRange, lastStart: Int? = nil, intermediate: Bool = false) -> Bool {
        settle(0.4)
        let visible = view.visibleRect
        let cursor = caret()
        // Asking for the IME rectangle can itself move TextKit fragments.
        let last = lastStart == nil ? nil : view.visibleRows().last?.first
        let input = anchor()
        let rows = view.visibleRows()
        let hit = last.map { view.characterIndexForInsertion(at: NSPoint(x: $0.minX + 1, y: $0.midY)) }
        if let lastStart { print("last row expected", lastStart, "hit", hit ?? -1) }
        let line = (view.string as NSString).substring(to: expected.location).filter { $0 == "\n" }.count
        let gaps = zip(rows, rows.dropFirst()).map { $1.first.midY - $0.last.midY }
        let ok = hit == lastStart && view.selectedRange() == expected && cursor.height > 0 && rows.contains { $0.index == line }
            && visible.contains(NSPoint(x: cursor.midX, y: cursor.midY)) && abs(input.minY - cursor.minY) < 1
            && gaps.allSatisfy { abs($0 - view.paragraphFonts.bodyRowHeight) < 0.5 }
        if ok && intermediate { return true }
        print(ok ? "PASS" : "FAIL", label, "selection", view.selectedRange(), "line", line, "visible", visible,
              "caret", cursor, "anchor", input, "rows", rows.map(\.index), "centers", rows.map { $0.first.midY })
        if !ok { failures += 1 }
        return ok
    }

    let count = pick([20, 21, 24, 30])
    let long = String(repeating: "여름 ", count: pick([28, 26, 32]))
    let deep = (0..<count).map { ($0, $0 == count - 1 ? "" : long) }
    try start(deep)
    let end = view.selectedRange()
    precondition(end.location == view.string.utf16.count && caret().height > 0)
    window.setContentSize(NSSize(width: 360, height: 640))
    var grew = check("V9-grow", end, intermediate: true)
    if grew && seed == nil {
        try start(deep)
        view.viewWillStartLiveResize()
        for height in stride(from: 240, through: 640, by: 40) {
            window.setContentSize(NSSize(width: 360, height: height))
            settle(0.01)
        }
        view.viewDidEndLiveResize()
        grew = check("V9-grow", end, intermediate: true)
    }
    if grew {
        // Widening the window moves this indent beyond AppKit's last built-in tab stop.
        let tabs = String(repeating: "\t", count: 6)
        type(tabs)
        precondition(view.string.hasSuffix(tabs))
        window.setContentSize(frame.size)
        check("V9-grow", NSRange(location: end.location + tabs.utf16.count, length: 0))
    }

    try start((0..<6).map { ($0, String(repeating: sample, count: $0 % 3)) })
    window.setContentSize(frame.size)
    settle(0.05)
    type(pick(["가", "나", "한"]))
    view.moveUp(nil)
    settle(0.05)
    let before = view.selectedRange()
    precondition(caret().height > 0 && before.length == 0)
    window.setContentSize(small)
    check("V10-shrink", before)

    try start((0..<14).map { (0, $0 < 12 ? "행\($0)" + String(repeating: sample, count: $0 % 4) : "") })
    let pair = pick(["\n가\n나\n", "\n한\n글\n", "\n다\n라\n"])
    for _ in 0..<2 {
        type(pair)
        settle(0.05)
    }
    view.moveRowUp(nil)
    settle(0.25)
    view.deleteBackward(nil)
    precondition(view.string.hasSuffix(String(pair.dropLast())))
    let lastStart = view.string.utf16.count - 1
    check("V11-hit", NSRange(location: lastStart - 1, length: 0), lastStart: lastStart)

    try start((0..<14).map { (0, $0 == 13 ? "" : "행\($0)") })
    view.moveUp(nil)
    view.moveUp(nil)
    type(String(repeating: " ", count: pick([32, 30, 36])))
    view.undo(nil)
    settle(0.05)
    let join = view.selectedRange().location
    precondition(join > 0 && (view.string as NSString).character(at: join - 1) == 10)
    view.deleteBackward(nil)
    check("V12-join", NSRange(location: join - 1, length: 0))
    return failures
}
