import AppKit

@MainActor func treeProbes(seed: UInt64?) throws -> Int {
    var random = EditRandom(state: seed ?? 0)
    func pick<T>(_ values: [T]) -> T { seed == nil ? values[0] : random.pick(values) }
    let a = pick(["A", "가", "👩🏽‍💻", ""])
    let parent = pick(["P", "부모", "한", "🇰🇷"])
    let child = pick(["C", "자식", "옆 행", ""])
    let newline = pick(["\n", "\r\n", "\r"])
    let marked = "가" + newline + "끝"
    let prefix = "가\n끝" + a + "\nB\n"
    var failures = 0
    window.setContentSize(frame.size)

    // Committing the mark adds a row above the clicked parent. Its ID stays the same.
    enum Control: String, CaseIterable {
        case fold = "T1-fold", arrow = "T2-focus", bullet = "T5-bullet"
    }
    for control in Control.allCases {
        try loadRows([(0, a), (0, "B"), (2, parent), (3, child)])
        mark("ㄱ")
        mark(marked)
        settle(0.03)
        guard view.hasMarkedText(), let target = view.visibleRows().first(where: { $0.id == 3 }),
              let arrow = target.arrow else { throw CocoaError(.coderInvalidValue) }
        let rect = switch control {
        case .fold: target.handle.offsetBy(dx: -15, dy: 0)
        case .arrow: arrow
        case .bullet: target.handle
        }
        let point = view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        // The mark can change the row at this point between mouseDown and mouseUp.
        for phase: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
            let click = NSEvent.mouseEvent(with: phase, location: point, modifierFlags: [],
                                           timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                           eventNumber: 1, clickCount: 1, pressure: 1)!
            if phase == .leftMouseDown { view.mouseDown(with: click) } else { view.mouseUp(with: click) }
        }
        let focus = control != .fold
        if focus { type("X") }
        let data = try view.fileData()
        try view.verifySaved(data)
        let stored = try Outline(data: data).rows.map(\.text).joined(separator: "\n")
        let branch = (focus ? "X" : "") + parent + "\n" + child
        let expected = focus ? branch : prefix + parent
        let ok = !view.hasMarkedText() && view.string == expected && stored == prefix + branch
        print(ok ? "PASS" : "FAIL", control.rawValue, "mark", marked.debugDescription,
              "target", target.id, "expected", expected.debugDescription, "view", view.string.debugDescription,
              "stored", stored.debugDescription)
        if !ok { failures += 1 }
    }
    // Committing a split in an expanded parent moves the second part past its children.
    // The replacement and forward delete still address the pre-commit display.
    for forward in [false, true] {
        let b = forward ? pick(["B", "나", "字"]) : pick(["AB", "가나", "🙂"])
        let c = pick(["CD", "다라", "뒤쪽"])
        try loadRows([(0, a), (1, b), (1, c)])
        let beforeInput = try view.fileData()
        select(a.utf16.count)
        mark("ㄱ")
        mark("가\n끝")
        let before = a + "가\n끝"
        precondition(view.hasMarkedText() && view.string == before + "\n" + b + "\n" + c)
        if forward {
            view.deleteForward(nil)
        } else {
            type("X", replacing: NSRange(location: before.utf16.count + 1, length: b.utf16.count))
        }
        let data = try view.fileData()
        try view.verifySaved(data)
        let rows = try Outline(data: data).rows
        let expected = [a + "가", forward ? b : "X", c, "끝"]
        let displayed = view.string
        let committed = !view.hasMarkedText() && displayed == expected.joined(separator: "\n")
            && rows.map(\.id) == [1, 2, 3, 4] && rows.map(\.depth) == [0, 1, 1, 0] && rows.map(\.text) == expected
        // A rejected boundary delete leaves only the composition to undo.
        view.undo(nil)
        if !forward { view.undo(nil) }
        let undone = try view.fileData() == beforeInput && window.undoManager?.canUndo == false
        view.redo(nil)
        if !forward { view.redo(nil) }
        let redone = try view.fileData() == data && view.string == displayed
        let ok = committed && undone && redone
        print(ok ? "PASS" : "FAIL", forward ? "T4-delete" : "T3-replace", "expected", expected,
              "view", displayed.debugDescription, "undo", undone, "redo", redone,
              "stored", String(decoding: data, as: UTF8.self))
        if !ok { failures += 1 }
    }
    return failures
}
