import Foundation

@MainActor
func checkInlineRuns() throws {
    let bold = InlineStyle(marks: InlineStyle.bold)
    let italics = InlineStyle(marks: InlineStyle.italic)
    let combined = InlineStyle(marks: InlineStyle.bold | InlineStyle.italic)
    let link = InlineStyle(href: "https://example.org/회의")
    func run(_ start: Int, _ count: Int, _ style: InlineStyle) -> InlineRun {
        InlineRun(range: NSRange(location: start, length: count), style: style)
    }
    func addItalics(_ old: InlineStyle) -> InlineStyle {
        InlineStyle(marks: old.marks | InlineStyle.italic, href: old.href)
    }
    let first = Row(id: 1, depth: 0, text: "봄🌷소식", runs: [run(1, 3, bold)])
    let next = Row(id: 2, depth: 0, text: "둘", runs: [run(0, 1, link)])
    let source = try Outline(preorder: [first, next])
    let tree = try source.copying()
    let mixed = first.styling(NSRange(location: 0, length: 3), addItalics)
    precondition(mixed == [run(0, 1, italics), run(1, 2, combined), run(3, 1, bold)])
    try tree.setRuns(mixed, at: 0)
    let expanded = tree.rows[0].styling(NSRange(location: 0, length: 5), addItalics)
    precondition(expanded == [run(0, 1, italics), run(1, 3, combined), run(4, 1, italics)])
    precondition(tree.rows[0].styling(NSRange(location: 1, length: 2)) { _ in InlineStyle() }
                 == [run(0, 1, italics), run(3, 1, bold)])
    precondition(source.rows[0].runs == first.runs && tree.change(from: source)?.after == 0..<1)
    let edited = try tree.data()
    let unedited = try source.data()
    precondition(edited != unedited && tree.rows[0].text == first.text)
    let unchanged = try tree.copying()
    try unchanged.setRuns(mixed, at: 0)
    precondition(unchanged.change(from: tree)?.after.isEmpty == true)

    let (split, _) = try source.editing(.split, 0...0, "봄🌷\n소식")!
    precondition(split.rows.map(\.runs) == [[run(1, 2, bold)], [run(0, 1, bold)], next.runs])
    let (joined, _) = try split.editing(.backspace, 1...1)!
    precondition(joined.rows.map(\.runs) == source.rows.map(\.runs))
    let (prepended, _) = try source.editing(.split, 0...0, "\n봄🌷소식")!
    precondition(prepended.rows.map(\.runs) == [[], first.runs, next.runs])
    let (joinedLink, _) = try source.editing(.replace, 0...1, "봄🌷둘")!
    precondition(joinedLink.rows[0].runs == [run(1, 2, bold), run(3, 1, link)])
    let (pasted, _) = try source.replacing([(0...1, "봄🌷\n\t첫")], pasting: true, suffix: "둘")!
    precondition(pasted.rows.map(\.runs) == [[run(1, 2, bold)], [run(1, 1, link)]])
    let entire = NSRange(location: 0, length: 7)
    let (unchangedPaste, _) = try source.replacing([(0...1, "봄🌷소식\n둘", [entire])], pasting: true)!
    precondition(unchangedPaste === source)
    let (clone, _) = try source.editing(.duplicate, 0...0)!
    precondition(clone.rows.map(\.runs) == [first.runs, first.runs, next.runs])
    let (child, _) = try source.placingBranch(at: 0, .firstChild, target: 1, copy: true)!
    precondition(child.rows.map(\.runs) == [first.runs, next.runs, first.runs])
    let (rotated, _) = try source.editing(.upRows, 1...1)!
    precondition(rotated.rows.map(\.runs) == [next.runs, first.runs])
    let original = try Outline(data: unedited)
    precondition(original.rows.map(\.runs) == source.rows.map(\.runs))
    try rotated.setStyle(.heading2, at: 1)
    let saved = try rotated.data()
    let reopened = try Outline(data: saved)
    precondition(reopened.rows.map(\.id) == rotated.rows.map(\.id))
    precondition(reopened.rows.map(\.runs) == rotated.rows.map(\.runs) && reopened.rows[1].style == .heading2)
    var corrupt = try JSONSerialization.jsonObject(with: saved) as! [String: Any]
    corrupt["formatting"] = ["999": [["range": [0, 1], "style": ["marks": 1]]]]
    let missing = try JSONSerialization.data(withJSONObject: corrupt)
    corrupt["formatting"] = ["1": [["range": [Int.max, Int.max], "style": ["marks": 1]]]]
    let overflow = try JSONSerialization.data(withJSONObject: corrupt)
    corrupt["formatting"] = ["1": [["range": "broken"]]]
    let malformed = try JSONSerialization.data(withJSONObject: corrupt)
    for input in [Data(), Data([0xff]), Data("{}".utf8), missing, overflow, malformed] {
        do {
            _ = try Outline(data: input)
            preconditionFailure("손상된 문서 허용")
        } catch CocoaError.fileReadCorruptFile {}
    }

    let code = Row(id: 1, depth: 0, text: "첫\u{2028}둘\u{2028}셋", style: .code, runs: [run(2, 1, bold)])
    let block = try Outline(preorder: [code])
    let (plain, _) = try block.editing(.replaceParagraphs, 0...0, code.storedText)!
    precondition(plain.rows.map(\.runs) == [[], [run(0, 1, bold)], []])

    let linkedEnd = try Outline(preorder: [Row(id: 1, depth: 0, text: "가🌱가🌱가🌱", runs: [run(6, 3, link)])])
    let (shortened, _) = try linkedEnd.replacing([(0...0, "가🌱가🌱", [NSRange(location: 0, length: 6)])])!
    precondition(shortened.rows[0].runs == [run(3, 3, link)])
    let (expandedRows, _) = try linkedEnd.editing(.split, 0...0, "\n가🌱가🌱가🌱")!
    let (twoRows, _) = try expandedRows.replacing([(0...1, "\n가🌱", [entire])], pasting: true, suffix: "가🌱")!
    precondition(twoRows.rows.map(\.runs) == [[], [run(3, 3, link)]])

    let outside = [NSRange(location: 0, length: 1), NSRange(location: 4, length: 1)]
    let (removed, _) = try source.replacing([(0...0, "🌷소", outside)])!
    precondition(removed.rows[0].runs == [run(0, 3, bold)])
    let (inserted, _) = try source.replacing([(0...0, "첫\n둘", outside)], pasting: true, suffix: "🌷소")!
    precondition(inserted.rows.map(\.runs) == [[], [run(1, 3, bold)], next.runs])

    let linkedMiddle = Row(id: 1, depth: 0, text: "가🌱가🌱가🌱", runs: [run(3, 3, link)])
    let blockRow = Row(id: 2, depth: 0, text: "가🌱\u{2028}뒤", style: .code, language: "swift")
    let boundary = try Outline(preorder: [linkedMiddle, blockRow])
    let edits: [Outline.Replacement] = [(0...0, "가🌱가🌱", []), (1...1, "뒤", [])]
    let selected = [NSRange(location: 3, length: 7)]
    let (merge, _) = try boundary.replacing(edits, splits: [(0...1, selected)])!
    precondition(merge.rows[0].runs.isEmpty && merge.rows[1].language == "swift")
    let ends = [NSRange(location: 0, length: 3), NSRange(location: 6, length: 4)]
    let (kept, _) = try boundary.replacing(edits, splits: [(0...1, ends)])!
    let restored = try Outline(data: kept.data())
    precondition(restored.rows[0].runs == [run(0, 3, link)] && restored.rows[1].id == blockRow.id)

    // Pasting two copies at the first selection moves the unselected middle copy to the end.
    let gaps = [NSRange(location: 0, length: 3), NSRange(location: 6, length: 3)]
    let (shifted, _) = try boundary.replacing([(0...0, linkedMiddle.text, gaps)])!
    precondition(shifted.rows[0].runs == [run(6, 3, link)] && shifted.change(from: boundary)?.after == 0..<1)
    precondition(boundary.rows[0].runs == linkedMiddle.runs && boundary.change(from: shifted)?.after == 0..<1)
    let noMarks = try Outline(preorder: [Row(id: 1, depth: 0, text: linkedMiddle.text)])
    let (noUndo, _) = try noMarks.replacing([(0...0, linkedMiddle.text, gaps)])!
    precondition(noUndo === noMarks)
    let (withHead, _) = try boundary.editing(.split, 0...0, "\n" + linkedMiddle.text)!
    let across = [NSRange(location: 0, length: 4), NSRange(location: 7, length: 3)]
    let (moved, _) = try withHead.replacing([(0...1, "\n가🌱가🌱", across)], pasting: true, suffix: "가🌱")!
    precondition(moved.rows[1].runs == [run(6, 3, link)] && moved.rows[2].language == "swift")

    let repeated = try Outline(preorder: [Row(id: 1, depth: 0, text: "가가가", runs: [run(1, 2, link)])])
    try repeated.setText("가가", at: 0, replacing: NSRange(location: 0, length: 1))
    precondition(repeated.rows[0].runs == [run(0, 2, link)])
    try repeated.setText("가🌷가", at: 0, replacing: NSRange(location: 1, length: 0))
    precondition(repeated.rows[0].runs == [run(0, 4, link)])
    try repeated.setText("가🌷가!", at: 0)
    precondition(repeated.rows[0].runs == [run(0, 4, link)])

    for runs in [[run(0, 0, bold)], [run(2, 1, bold)], [run(0, 2, bold)],
                 [run(0, 4, bold), run(3, 1, link)], [run(1, 5, link)],
                 [run(Int.max, Int.max, bold)], [run(0, 1, InlineStyle())]] {
        do {
            try source.setRuns(runs, at: 0)
            preconditionFailure("잘못된 서식 범위 허용")
        } catch CocoaError.coderInvalidValue {}
        precondition(source.rows[0].runs == first.runs)
    }

    let address = "www.example.org"
    let unlinked = InlineStyle(marks: InlineStyle.noAutoLink)
    let suppressed = Row(id: 1, depth: 0, text: address, runs: [run(0, address.utf16.count, unlinked)])
    let roundTrip = try Outline(data: Outline(preorder: [suppressed]).data())
    precondition(roundTrip.rows[0].text == address && roundTrip.rows[0].runs == suppressed.runs)
    precondition(InlineStyle.mask == 31 && InlineStyle(marks: 31, href: link.href).isValid)
    precondition(link.isValid && InlineStyle(marks: InlineStyle.mask).isValid)
    for address in ["http://[::1]:80", "https://example.org/주소?q=hello%20world", "https://봄.한국"] {
        precondition(InlineStyle(href: address).isValid, address)
    }
    precondition(!InlineStyle(marks: -1).isValid && !InlineStyle(marks: 32).isValid)
    for url in ["https://", "http:///a", "file:///tmp", "https://u:p@a", "https://a/a b",
                "https://a:", "https://[]", "https://a%20b", "https://a/100%", "https://a/%gg",
                "https://a\\b", "https://a:0", "https://a:65536", "http://a:" + String(repeating: "9", count: 32),
                "https://a/" + String(repeating: "봄", count: 680)] {
        precondition(!InlineStyle(href: url).isValid, url)
    }
}
