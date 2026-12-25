import AppKit

struct EditRandom {
    var state: UInt64

    mutating func pick<T>(_ choices: [T]) -> T {
        state = 2862933555777941757 &* state &+ 3037000493
        return choices[Int(state >> 32) % choices.count]
    }
}

// Repeatable exploration, not a failure rate for normal usage. Each counter counts
// sequences with at least one occurrence, so a sequence can affect several counters.
@MainActor func stress(seed: UInt64, trial selected: Int? = nil) throws -> Int {
    let fixtures = [
        [(0, "가"), (0, "나"), (0, "")],
        [(0, "가"), (1, "나"), (0, "")],
        [(0, "가"), (1, "나"), (1, "")],
        [(0, "가"), (1, "나"), (2, "다"), (2, "")],
        [(0, ""), (0, ""), (0, "")]
    ]
    let operations = ["가", "나", "😀", "아", "↵", "↵", "↵", "↵", "⌫", "⌫", "⌫", "⌦", "⇥", "⇤",
                      "⌃⌘↑", "⌃⌘↓", "↑", "↑", "↑", "↓", "↓", "←", "→", "⌘←", "⌘→", "⌘Z", "⇧⌘Z", "⌘↑", "⌘↓"]
    var random = EditRandom(state: seed)
    var counts: [String: Int] = [:]
    var flagged = 0
    settle(0.02)
    for trial in 1...200 {
        let sequence = (0..<25).map { _ in random.pick(operations) }
        if let selected, selected != trial { continue }
        if selected != nil { print("seed", seed, "trial", trial, sequence.joined(separator: " ")) }
        try autoreleasepool {
            let index = (trial - 1) % fixtures.count
            let rows = fixtures[index].enumerated().map { i, pair in
                ["id": i + 1, "parent": pair.0, "text": pair.1] as [String: Any]
            }
            try view.load(JSONSerialization.data(withJSONObject: ["version": 1, "rows": rows]))
            select(view.string.utf16.count)
            var actions: [String] = []
            var seen: Set<String> = []
            func record(_ issue: String) {
                if seen.insert(issue).inserted {
                    print("seed", seed, "trial", trial, "step", actions.count, issue,
                          "fixture", index, actions.joined(separator: " "))
                    counts[issue, default: 0] += 1
                }
            }
            for op in sequence {
                actions.append(op)
                switch op {
                case "↵": view.insertNewline(nil)
                case "⌫": view.deleteBackward(nil)
                case "⌦": view.deleteForward(nil)
                case "⇥": view.insertTab(nil)
                case "⇤": view.insertBacktab(nil)
                case "⌃⌘↑": view.moveRowUp(nil)
                case "⌃⌘↓": view.moveRowDown(nil)
                case "↑": view.moveUp(nil)
                case "↓": view.moveDown(nil)
                case "←": view.moveLeft(nil)
                case "→": view.moveRight(nil)
                case "⌘←": view.moveToBeginningOfLine(nil)
                case "⌘→": view.moveToEndOfLine(nil)
                case "⌘Z": view.undo(nil)
                case "⇧⌘Z": view.redo(nil)
                case "⌘↑": view.moveToBeginningOfDocument(nil)
                case "⌘↓": view.moveToEndOfDocument(nil)
                default: type(op)
                }
                settle(0.002)
                let stored = try Outline(data: view.fileData()).rows
                let layout = view.visibleRows()
                if !view.string.utf8.elementsEqual(stored.map(\.text).joined(separator: "\n").utf8) { record("text") }
                if stored.map(\.id) != layout.map(\.id) { record("row IDs") }
                if !layout.allSatisfy({ view.paintedHandle(for: $0) == $0.handle }) { record("painted handles") }
                if !zip(layout, layout.dropFirst()).allSatisfy({
                    $0.last.maxY <= $1.first.minY && $0.handle.maxY <= $1.handle.minY
                        && abs($1.first.midY - $0.last.midY - RowLayout.lineHeight) < 0.5
                }) {
                    record("row spacing")
                }
                let c = caret()
                let a = anchor()
                if c.height == 0 { record("hidden caret") }
                let position = view.selectedRange().location
                if position > view.string.utf16.count {
                    record("selection")
                } else {
                    let line = (view.string as NSString).substring(to: position).filter { $0 == "\n" }.count
                    if let active = layout.first(where: { $0.index == line }) {
                        if c.midY < active.first.minY || c.midY > active.last.maxY { record("caret row") }
                        if active.first.width == 0, abs(c.minX - active.first.minX) >= 1 { record("blank caret") }
                    } else {
                        record("missing caret row")
                    }
                }
                if let last = stored.last, last.text.isEmpty,
                   view.selectedRange().location == view.string.utf16.count,
                   abs(c.minX - (51 + 24 * CGFloat(last.depth))) > 0.5 { record("trailing caret") }
                if abs(c.minX - a.minX) >= 1 { record("anchor x") }
                if abs(c.minY - a.minY) >= 1 { record("anchor y") }
                for row in layout where abs(row.first.minX - (51 + 24 * CGFloat(row.depth))) > 0.5 {
                    record(row.index == stored.count - 1 && stored.last?.text == "" ? "trailing blank" : "other indent")
                }
            }
            if !seen.isEmpty { flagged += 1 }
        }
        if (trial - 1).isMultiple(of: 5) { settle(0.001) }
    }
    print("seed", seed, "|", selected == nil ? 200 : 1, "× 25 | flagged", flagged, counts)
    return flagged
}
