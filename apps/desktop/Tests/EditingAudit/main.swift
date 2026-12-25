import AppKit

// Use an isolated editor, never the user's documents or input source.
final class AuditWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

// A forced snapshot repaints stale controls and hides the bug. Observe normal draws instead.
final class AuditEditor: OutlineEditor {
    private let board = NSPasteboard.withUniqueName()
    override var editingPasteboard: NSPasteboard { board }

    // AppKit can move a cached fragment after a reflow without repainting it.
    private struct Paint {
        weak var fragment: OutlineFragment?
        let localFirst: CGRect
        let controls: RowLayout.Controls
    }
    private var paints: [UInt64: Paint] = [:]

    func paintedHandle(for row: RowLayout) -> CGRect? {
        guard let paint = paints[row.id], paint.controls == row.controls,
              let fragment = paint.fragment, row.fragment == nil || row.fragment === fragment else { return nil }
        let origin = fragment.layoutFragmentFrame.origin
        let inset = textContainerOrigin
        let first = paint.localFirst.offsetBy(dx: origin.x + inset.x, dy: origin.y + inset.y)
        return RowLayout.handle(for: first)
    }

    override func drawControls(for rows: [RowLayout], at point: CGPoint) {
        super.drawControls(for: rows, at: point)
        guard let fragment = rows.first?.fragment else { return }
        for row in rows {
            // Reapply the fragment origin before computing the midpoint, in the same order as RowLayout.
            let first = row.first.offsetBy(dx: -row.origin.x, dy: -row.origin.y)
            paints[row.id] = Paint(fragment: fragment, localFirst: first, controls: row.controls)
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let frame = NSRect(x: 0, y: 0, width: 760, height: 640)
let window = AuditWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
let view = AuditEditor(frame: frame)
view.allowsMotion = !CommandLine.arguments.contains("--no-motion")
let scroll = NSScrollView(frame: frame)
window.alphaValue = 0
window.ignoresMouseEvents = true
scroll.hasVerticalScroller = true
scroll.autohidesScrollers = true
scroll.documentView = view
window.contentView = scroll
window.makeFirstResponder(view)
window.orderBack(nil)
defer {
    view.editingPasteboard.releaseGlobally()
    window.orderOut(nil)
}

let here = NSRange(location: NSNotFound, length: 0)
@MainActor func type(_ text: String, replacing range: NSRange = here) {
    view.insertText(text, replacementRange: range)
}
@MainActor func select(_ start: Int, _ length: Int = 0) {
    view.setSelectedRange(NSRange(location: start, length: length))
}
@MainActor func mark(_ text: String) {
    view.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0), replacementRange: here)
}
@MainActor func settle(_ seconds: Double = 0.25) {
    window.displayIfNeeded()
    CATransaction.flush()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    window.displayIfNeeded()
}
@MainActor func caret() -> NSRect {
    view.subviews.first { $0 is NSTextInsertionIndicator && !$0.isHidden }?.frame ?? .zero
}
@MainActor func anchor() -> NSRect {
    let screen = view.firstRect(forCharacterRange: view.selectedRange(), actualRange: nil)
    return view.convert(window.convertFromScreen(screen), from: nil)
}
@MainActor func load(_ text: String = "") throws {
    try view.load(Outline().data())
    if !text.isEmpty {
        type(text)
        try view.load(view.fileData())
    }
    window.displayIfNeeded()
}
@MainActor func loadRows(_ input: [(parent: Int, text: String)]) throws {
    let rows = input.enumerated().map { i, row in
        ["id": i + 1, "parent": row.parent, "text": row.text] as [String: Any]
    }
    try view.load(JSONSerialization.data(withJSONObject: ["version": 1, "rows": rows]))
}
@MainActor func document(_ label: String, expected: String? = nil) throws {
    let stored = try Outline(data: view.fileData()).rows.map(\.text).joined(separator: "\n")
    print(label, "view", view.string.debugDescription, "stored", stored.debugDescription,
          "selection", view.selectedRange(), "marked", view.hasMarkedText())
    precondition(!view.hasMarkedText() && view.string.utf8.elementsEqual(stored.utf8), label)
    if let expected { precondition(stored.utf8.elementsEqual(expected.utf8), label) }
}
@MainActor func geometry(_ label: String, depths: [Int]) throws {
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
    precondition(bottom.count == 2 && bottom.last!.handle.midY - bottom.first!.handle.midY == RowLayout.lineHeight,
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
    let expected = (1...3).map { top + CGFloat($0) * RowLayout.lineHeight }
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

@MainActor func viewport() throws {
    window.setContentSize(NSSize(width: 360, height: 220))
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

func usage() -> Never {
    print("usage: apps/desktop/Tests/EditingAudit/run.sh [--no-motion] [--viewport [SEED ...] | --composition [SEED ...] | --stress [SEED ...] | --trial SEED NUMBER | --edges [SEED ...] | --probes [SEED ...] | --ranges [SEED ...] | --crash]")
    exit(2)
}

let arguments = CommandLine.arguments.dropFirst().filter { $0 != "--no-motion" }
switch arguments.first {
case nil:
    // The wrap points below require a non-overlay scroller. Exercise its first appearance
    // before any other document can prime TextKit's viewport.
    scroll.scrollerStyle = .legacy
    try caretAfterViewportChanges()
    try levels()
    try input()
    try paintedRows()
    try adjacentBlanks()
    try unchangedBlankSuffix()
    try deleteNearDocumentEnd()
    try indentBlanks()
    try viewport()
    try trailingCaretAfterReopen()
    try wrappedCaret()
    try caretAfterReflow()
    try multilineHandles()
case "--crash" where arguments.count == 1:
    try replaceEarlierRow()
case "--viewport", "--composition", "--stress", "--edges", "--probes", "--ranges":
    let seeds = arguments.dropFirst().compactMap { UInt64($0) }
    guard seeds.count == arguments.count - 1 else { usage() }
    var failures = 0
    if arguments.first == "--viewport" {
        let original: [UInt64] = [42424, 77771, 318, 16, 20002, 261225, 909, 808, 707, 100000007]
        for seed in seeds.isEmpty ? original : seeds { failures += try viewportStress(seed: seed) }
    } else if arguments.first == "--composition" {
        try selectedMarkBeforeReplacement()
        try selectedMarkAfterReplacement()
        try movePastMarkedBreak()
        let original: [UInt64] = [1408, 661, 345067, 770077, 247, 8128, 65537, 15, 29, 20261225]
        for seed in seeds.isEmpty ? original : seeds { failures += try compositionStress(seed: seed) }
    } else if arguments.first == "--probes" {
        for seed in seeds.isEmpty ? [nil] : seeds.map(Optional.some) {
            print("probes", seed.map(String.init) ?? "minimal", "motion", view.motionEnabled)
            failures += try windowProbes(seed: seed)
            failures += try inputProbes(seed: seed)
            failures += try treeProbes(seed: seed)
            failures += try multiProbes(seed: seed)
        }
        print("probes failed", failures)
    } else if arguments.first == "--ranges" {
        for seed in seeds.isEmpty ? [92000] : seeds { failures += try rangeStress(seed: seed, board: view.editingPasteboard) }
    } else if arguments.first == "--stress" {
        for seed in seeds.isEmpty ? [103] : seeds { failures += try stress(seed: seed) }
    } else if seeds.isEmpty {
        failures = try edges()
    } else {
        for seed in seeds { failures += try edges(seed: seed) }
    }
    if failures > 0 { exit(1) }
case "--trial" where arguments.count == 3:
    guard let seed = UInt64(arguments[1]), let trial = Int(arguments[2]), (1...200).contains(trial) else { usage() }
    if try stress(seed: seed, trial: trial) > 0 { exit(1) }
default:
    usage()
}
