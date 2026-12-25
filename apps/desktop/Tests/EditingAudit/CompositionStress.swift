import AppKit

// The order of commands and random draws fixes the seed and trial numbers in the audit.
private enum CompositionCommand: String, CaseIterable {
    case insert, delete, forward, left, right, up, down, start, end, all, direct, redirect, redirectMark
    case markempty, empty, wordBack, wordForward, lineStart, lineEnd, undo, commit
}

@MainActor func compositionStress(seed: UInt64) throws -> Int {
    let reference = NSTextView(usingTextLayoutManager: true)
    reference.frame = frame
    reference.isRichText = false
    // Vertical navigation picks the nearest insertion point in points. The default
    // Helvetica and the editor's system font put B on opposite sides of an emoji's midpoint.
    guard let font = view.font else { throw CocoaError(.coderInvalidValue) }
    reference.font = font
    reference.allowsUndo = false
    reference.isAutomaticQuoteSubstitutionEnabled = false
    reference.isAutomaticDashSubstitutionEnabled = false
    reference.isAutomaticTextReplacementEnabled = false
    reference.isHorizontallyResizable = false
    let referenceWindow = AuditWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    referenceWindow.alphaValue = 0
    referenceWindow.ignoresMouseEvents = true
    referenceWindow.contentView = reference
    referenceWindow.makeFirstResponder(reference)
    referenceWindow.orderBack(nil)
    defer { referenceWindow.orderOut(nil) }

    var random = EditRandom(state: seed)
    var counts: [String: Int] = [:]
    func boundaries(_ text: String) -> [Int] {
        text.indices.map { $0.utf16Offset(in: text) } + [text.utf16.count]
    }
    func range(in text: String) -> NSRange {
        let points = boundaries(text)
        let a = random.pick(points)
        let b = random.pick(points)
        return NSRange(location: min(a, b), length: abs(a - b))
    }
    func normalized(_ text: String) -> String {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: "\n")
    }
    func storedText() throws -> String {
        try Outline(data: view.fileData()).rows.map(\.text).joined(separator: "\n")
    }
    func both(_ perform: (NSTextView) -> Void) {
        perform(view)
        perform(reference)
    }
    func marked(_ text: String, at position: Int? = nil, replacing range: NSRange = here) {
        let caret = NSRange(location: position ?? text.utf16.count, length: 0)
        both { $0.setMarkedText(text, selectedRange: caret, replacementRange: range) }
    }
    func composing(_ initial: String) throws -> Bool {
        try storedText().utf8.elementsEqual(initial.utf8) && view.string.utf8.elementsEqual(reference.string.utf8)
            && view.selectedRange() == reference.selectedRange() && view.hasMarkedText() == reference.hasMarkedText()
    }

    func run(_ trial: Int) throws {
        let a = random.pick(["A", "가", "🦊", "🇰🇷", "한", "e\u{301}", "👩🏽‍💻", ""])
        let b = random.pick(["B", "나", "😇", "e\u{301}", ""])
        let c = random.pick(["CD", "문자", "일이삼", ""])
        let initial = a + "\n" + b + "\n" + c
        let selection = range(in: initial)
        try loadRows([(0, a), (0, b), (0, c)])
        reference.unmarkText()
        reference.string = initial
        reference.setSelectedRange(selection)
        view.setSelectedRange(selection)
        let first = random.pick(["ㄱ", "아", "가", "e\u{301}", "🤣", "x"])
        let second = random.pick(["가", "⌘", "\n", "이\n나", "가\r\n나", "\r\n", "👩🏽‍💻", "가", "🐈", "가치", "국제기구"])
        let update = random.pick([true, true, true, false, false])
        let command = random.pick(CompositionCommand.allCases)
        let value = random.pick(["Z", "한", "🐈", "가\n나", "\n", "\r\n", ""])
        var path = [initial.debugDescription, selection.description]
        func flag(_ issue: String) throws {
            counts[issue, default: 0] += 1
            print("seed", seed, "trial", trial, issue, path.joined(separator: " → "))
            print("result r6", view.string.debugDescription, view.selectedRange(), view.markedRange(),
                  "stored", try storedText().debugDescription, "AppKit", reference.string.debugDescription,
                  reference.selectedRange(), reference.markedRange())
        }

        guard view.selectedRange() == reference.selectedRange() else { return try flag("selection") }
        if command != .direct {
            marked(first)
            path.append("mark " + first.debugDescription)
            guard try composing(initial) else { return try flag("first") }
            if update {
                let position = random.pick(boundaries(second))
                marked(second, at: position)
                path.append("mark " + second.debugDescription + "@\(position)")
                guard try composing(initial) else { return try flag("second") }
            }
        }
        path.append(command.rawValue)
        switch command {
        case .direct, .insert:
            both { $0.insertText(value, replacementRange: here) }
            path.append(value.debugDescription)
        case .delete: both { $0.deleteBackward(nil) }
        case .forward: both { $0.deleteForward(nil) }
        case .left: both { $0.moveLeft(nil) }
        case .right: both { $0.moveRight(nil) }
        case .up: both { $0.moveUp(nil) }
        case .down: both { $0.moveDown(nil) }
        case .start: both { $0.moveToBeginningOfLine(nil) }
        case .end: both { $0.moveToEndOfLine(nil) }
        case .all: both { $0.selectAll(nil) }
        case .redirect, .redirectMark:
            let target = range(in: reference.string)
            path.append("\(target) " + value.debugDescription)
            if command == .redirect { both { $0.insertText(value, replacementRange: target) } }
            else { marked(value, replacing: target) }
        case .markempty: marked("")
        case .empty: both { $0.insertText("", replacementRange: here) }
        case .wordBack: both { $0.deleteWordBackward(nil) }
        case .wordForward: both { $0.deleteWordForward(nil) }
        case .lineStart: both { $0.deleteToBeginningOfLine(nil) }
        case .lineEnd: both { $0.deleteToEndOfLine(nil) }
        case .undo:
            view.undo(nil)
            guard try storedText().utf8.elementsEqual(initial.utf8),
                  view.string.utf8.elementsEqual(initial.utf8) else { return try flag("undo") }
            return
        case .commit: break
        }
        view.finishComposition()
        reference.unmarkText()
        let stored = try storedText()
        guard stored.utf8.elementsEqual(view.string.utf8) else { return try flag("desync-" + command.rawValue) }
        guard stored.utf8.elementsEqual(normalized(reference.string).utf8) else { return try flag("data-" + command.rawValue) }
        // An AppKit CRLF takes two UTF-16 units. r6 stores one LF per row break.
        let prefix = (reference.string as NSString).substring(to: reference.selectedRange().location)
        if view.selectedRange().location != normalized(prefix).utf16.count {
            try flag("caret-" + command.rawValue)
        }
    }

    let trials = 1_000
    for trial in 1...trials {
        try autoreleasepool { try run(trial) }
    }
    print("summary", seed, trials, counts.sorted { $0.key < $1.key })
    return counts.values.reduce(0, +)
}

@MainActor func selectedMarkBeforeReplacement() throws {
    try loadRows([(0, "A"), (0, "B")])
    select(1)
    view.setMarkedText("한글", selectedRange: NSRange(location: 0, length: 1), replacementRange: here)
    precondition(view.hasMarkedText() && view.selectedRange() == NSRange(location: 1, length: 1))
    type("X\nY", replacing: NSRange(location: 4, length: 1))
    precondition(!view.hasMarkedText() && view.string == "A한글\nX\nY")
    precondition(view.selectedRange() == NSRange(location: 1, length: 1))
    type("!")
    let stored = try Outline(data: view.fileData()).rows
    precondition(view.string == "A!글\nX\nY" && stored.map(\.text) == ["A!글", "X", "Y"])
}

@MainActor func selectedMarkAfterReplacement() throws {
    try loadRows([(0, "A"), (0, "B")])
    select(3)
    mark("ㄱ")
    view.setMarkedText("가\r\n나", selectedRange: NSRange(location: 0, length: 4), replacementRange: here)
    precondition(view.hasMarkedText() && view.selectedRange() == NSRange(location: 3, length: 4))
    type("앞\n뒤", replacing: NSRange(location: 0, length: 1))
    precondition(!view.hasMarkedText() && view.string == "앞\n뒤\nB가\n나")
    precondition(view.selectedRange() == NSRange(location: 5, length: 3))
    type("!")
    let stored = try Outline(data: view.fileData()).rows
    precondition(view.string == "앞\n뒤\nB!" && stored.map(\.text) == ["앞", "뒤", "B!"])
}

// AppKit determines the destination before it unmarks the CRLF. Selection and
// movement must still target the fox after the line break becomes a single LF.
@MainActor func movePastMarkedBreak() throws {
    for extend in [false, true] {
        try loadRows([(0, "🦊"), (0, "나"), (0, "")])
        mark("ㄱ")
        mark("\r\n")
        if extend { view.moveRightAndModifySelection(nil) } else { view.moveRight(nil) }
        view.finishComposition()
        let expected = extend ? NSRange(location: 1, length: 2) : NSRange(location: 3, length: 0)
        precondition(view.selectedRange() == expected)
        type("!")
        try document("CRLF move", expected: extend ? "\n!\n나\n" : "\n🦊!\n나\n")
    }
}
