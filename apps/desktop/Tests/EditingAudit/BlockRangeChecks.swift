import AppKit

// Compare flat text with a plain UTF-16 edit, and compare the complete tree
// (including styles and row IDs) between direct input and marked text.
@MainActor
func checkBlockRanges() throws {
    let (tree, _) = try Outline().editing(.replace, 0...0, "first\na\nlast\np\nA")!
    try tree.setStyle(.heading1, at: 0)
    try tree.setStyle(.checked, at: 2)
    for (index, body) in [(1, "a\nb"), (3, "p\nq")] {
        try tree.setStyle(.code, at: index)
        try tree.setText(body.codeLines, at: index)
    }
    let source = try tree.data()
    let flat = tree.rows.map(\.storedText).joined(separator: "\n") as NSString
    let motion = view.allowsMotion
    view.allowsMotion = false
    defer { view.allowsMotion = motion }

    func verify(_ expected: String, caret: Int, ranges: [NSRange]) throws -> Data {
        let data = try view.fileData()
        let saved = try Outline(data: data)
        let context = "ranges \(ranges), expected \(expected.debugDescription), got \(view.string.debugDescription)"
        precondition(view.string.plainLines == expected, context)
        precondition(view.string == saved.rows.map(\.text).joined(separator: "\n"), context)
        precondition(view.selectedRange() == NSRange(location: caret, length: 0), context)
        view.undo(nil)
        try view.verifySaved(source)
        precondition(view.selectedRanges.map(\.rangeValue) == ranges, context)
        view.redo(nil)
        try view.verifySaved(data)
        precondition(view.selectedRange() == NSRange(location: caret, length: 0), context)
        return data
    }

    func replace(_ range: NSRange, with value: String) throws {
        let input = value.replacingOccurrences(of: "\r\n", with: "\n")
        let expected = flat.replacingCharacters(in: range, with: input)
        let caret = range.location + input.utf16.count
        try view.load(source)
        view.setSelectedRange(range)
        type(value)
        let direct = try verify(expected, caret: caret, ranges: [range])
        try view.load(source)
        view.setSelectedRange(range)
        mark("ㅎ")
        type(value)
        let composed = try verify(expected, caret: caret, ranges: [range])
        precondition(direct == composed, "조합 결과가 다름 \(range), \(value.debugDescription)")
    }

    func edit(_ first: NSRange, _ last: NSRange, value: String) throws {
        let input = value.replacingOccurrences(of: "\r\n", with: "\n")
        let expected = NSMutableString(string: flat as String)
        expected.deleteCharacters(in: last)
        expected.replaceCharacters(in: first, with: input)
        let ranges = [first, last]
        try view.load(source)
        view.setSelectedRanges(ranges.map(NSValue.init(range:)), affinity: .downstream, stillSelecting: false)
        let caret: Int
        if value.isEmpty {
            view.deleteBackward(nil)
            caret = last.location - first.length
        } else {
            let board = view.editingPasteboard
            board.clearContents()
            precondition(board.setString(value, forType: .string))
            view.paste(nil)
            caret = first.location + input.utf16.count
        }
        _ = try verify(expected as String, caret: caret, ranges: ranges)
    }

    var single = 0, multiple = 0
    func checkPairs(startingWith first: NSRange) throws {
        let end = NSMaxRange(first)
        guard first.length <= 5, end + 1 < flat.length else { return }
        for next in (end + 1)..<flat.length {
            for length in 1...min(4, flat.length - next) {
                let last = NSRange(location: next, length: length)
                try autoreleasepool {
                    try edit(first, last, value: "")
                    try edit(first, last, value: "한")
                    try edit(first, last, value: "가\r\n나")
                }
                multiple += 3
            }
        }
    }
    for start in 0..<flat.length {
        for end in (start + 1)...flat.length {
            let range = NSRange(location: start, length: end - start)
            try autoreleasepool {
                try replace(range, with: "한")
                try replace(range, with: "가\r\n나")
            }
            single += 4
            try checkPairs(startingWith: range)
        }
    }
    print("서식·코드 블록 단일 선택 \(single)건, 다중 선택 \(multiple)건 통과")
}
