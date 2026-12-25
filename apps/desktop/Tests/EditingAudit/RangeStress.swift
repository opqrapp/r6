import AppKit

// These 29 pastes showed different text on screen and on disk at 66e281d.
private let reopenTrials: [UInt64: Set<Int>] = [
    92000: [53, 196], 92005: [49], 92013: [153], 92021: [29], 92023: [106], 92031: [113], 92038: [84, 169],
    3034: [190], 4043: [75], 10097: [236], 12115: [20], 15142: [245], 23214: [69], 28259: [129, 223],
    29268: [245], 30277: [207], 36331: [210], 43394: [215], 63574: [138], 73664: [174], 77700: [152],
    81736: [9], 83754: [30], 84763: [245], 86781: [195], 88799: [178]
]

@MainActor private func matchesReopenedDocument() throws -> Bool {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".r6")
    defer { try? FileManager.default.removeItem(at: file) }
    let data = try view.fileData()
    try data.write(to: file, options: .atomic)
    let reopened = OutlineDocument()
    try reopened.read(from: file, ofType: "r6")
    return try reopened.editor.fileData() == data && reopened.editor.string.utf8.elementsEqual(view.string.utf8)
}

// Flat siblings allow the same commands in r6 and in the AppKit reference editor.
@MainActor func rangeStress(seed: UInt64, board: NSPasteboard) throws -> Int {
    let reference = NSTextView(usingTextLayoutManager: true)
    reference.isRichText = false
    reference.frame = frame
    let tokens = ["A", "B", "나", "글", "x", "한", "\n", "\n", "한", "👩🏽‍💻", "🇰🇷", "e\u{301}", "👍🏻", " ", "🍎", "🙂"]
    let inserts = ["X", "Z\nY", "👩🏽‍💻", "\n", "한\n🇰🇷", "ABC\n가\n끝", "XY", "e\u{301}한"]
    enum Command: String {
        case paste, type, mark, newline, delete, forward, backward, word, end, beginning, paragraphStart, paragraphEnd, unmark
    }
    let commands: [Command] = [.paste, .paste, .paste, .paste, .type, .mark, .newline, .delete, .forward,
                               .backward, .word, .end, .beginning, .paragraphStart, .paragraphEnd, .unmark]
    var random = EditRandom(state: seed)
    // Keep the original 32 draws so earlier seed and trial numbers replay exactly.
    let draws = Array(0..<32)
    var counts: [String: Int] = [:]
    var failed = 0
    var reopened = 0
    for trial in 1...250 {
        try autoreleasepool {
            let size = random.pick([3, 4, 5, 6, 8, 10, 12, 15])
            let parts = (0..<size).map { _ in random.pick(tokens) }
            let text = parts.joined()
            var boundaries = (0...size).map { parts.prefix($0).joined().utf16.count }
            let count = size >= 6 ? random.pick([1, 2, 2, 2, 3]) : 2
            precondition(2 * count <= boundaries.count)
            let points = (0..<(2 * count)).map { _ in
                boundaries.remove(at: random.pick(draws) % boundaries.count)
            }.sorted()
            let selections = stride(from: 0, to: points.count, by: 2).map { i in
                NSValue(range: NSRange(location: points[i], length: points[i + 1] - points[i]))
            }
            let command = random.pick(commands)
            let value = random.pick(inserts)
            let reopen = reopenTrials[seed]?.contains(trial) == true
            if reopen { precondition(command == .paste && selections.count > 1) }
            try loadRows(text.components(separatedBy: "\n").map { (0, $0) })
            reference.string = text
            if command == .paste {
                board.clearContents()
                guard board.setString(value, forType: .string) else {
                    print("pasteboard write failed", seed, trial)
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            for editor in [reference, view] {
                editor.setSelectedRanges(selections, affinity: .downstream, stillSelecting: false)
                guard editor.selectedRanges == selections else { throw CocoaError(.coderInvalidValue) }
                switch command {
                case .paste:
                    guard editor.readSelection(from: board, type: .string) else {
                        print("pasteboard read failed", seed, trial, editor === view ? "view" : "reference")
                        throw CocoaError(.fileReadUnknown)
                    }
                case .type: editor.insertText(value, replacementRange: here)
                case .mark, .unmark:
                    editor.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
                    if command == .mark { editor.insertText("한", replacementRange: here) }
                    else { editor.unmarkText() }
                case .newline: editor.insertNewline(nil)
                case .delete: editor.delete(nil)
                case .forward: editor.deleteForward(nil)
                case .backward: editor.deleteBackward(nil)
                case .word: editor.deleteWordBackward(nil)
                case .end: editor.deleteToEndOfLine(nil)
                case .beginning: editor.deleteToBeginningOfLine(nil)
                case .paragraphStart: editor.deleteToBeginningOfParagraph(nil)
                case .paragraphEnd: editor.deleteToEndOfParagraph(nil)
                }
            }
            let stored = try Outline(data: view.fileData()).rows.map(\.text).joined(separator: "\n")
            let visible = view.string
            let ranges = view.selectedRanges
            var issues: [String] = []
            if !reference.string.utf8.elementsEqual(visible.utf8) { issues.append("text") }
            if ranges != reference.selectedRanges { issues.append("selection") }
            if !visible.utf8.elementsEqual(stored.utf8) { issues.append("storage") }
            @MainActor func verifyDisk(_ phase: String) throws {
                guard reopen else { return }
                if try !matchesReopenedDocument() { issues.append("reopen-" + phase) }
                reopened += 1
            }
            try verifyDisk("paste")
            let changed = window.undoManager?.canUndo == true
            if changed { view.undo(nil) }
            if !view.string.utf8.elementsEqual(text.utf8) || window.undoManager?.canUndo == true { issues.append("undo") }
            try verifyDisk("undo")
            if changed { view.redo(nil) }
            if !view.string.utf8.elementsEqual(visible.utf8) { issues.append("redo") }
            try verifyDisk("redo")
            guard !issues.isEmpty else { return }
            failed += 1
            if issues.contains("storage") || issues.contains(where: { counts[$0] == nil }) {
                print("seed", seed, "trial", trial, command.rawValue, issues, text.debugDescription, selections,
                      command == .type || command == .paste ? value.debugDescription : "",
                      "AppKit", reference.string.debugDescription, reference.selectedRanges,
                      "view", visible.debugDescription, ranges, "stored", stored.debugDescription)
            }
            for issue in issues { counts[issue, default: 0] += 1 }
        }
    }
    precondition(reopened == 3 * (reopenTrials[seed]?.count ?? 0))
    print("ranges", seed, "trials 250 reopened", reopened, "failed", failed, counts.sorted { $0.key < $1.key })
    return failed
}
