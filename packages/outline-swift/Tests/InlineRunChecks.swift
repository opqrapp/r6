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
    precondition(link.isValid && InlineStyle(marks: InlineStyle.mask).isValid)
    for address in ["http://[::1]:80", "https://example.org/주소?q=hello%20world", "https://봄.한국"] {
        precondition(InlineStyle(href: address).isValid, address)
    }
    precondition(!InlineStyle(marks: -1).isValid && !InlineStyle(marks: 16).isValid)
    for url in ["https://", "http:///a", "file:///tmp", "https://u:p@a", "https://a/a b",
                "https://a:", "https://[]", "https://a%20b", "https://a/100%", "https://a/%gg",
                "https://a\\b", "https://a:0", "https://a:65536", "http://a:" + String(repeating: "9", count: 32),
                "https://a/" + String(repeating: "봄", count: 680)] {
        precondition(!InlineStyle(href: url).isValid, url)
    }
}
