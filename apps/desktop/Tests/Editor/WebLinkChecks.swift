import AppKit

@MainActor
func checkEditorWebLinks() throws {
    let storage = editor.textStorage!
    let base = "https://example.com"
    let url = base + "/docs"
    func link(_ index: Int) -> String? {
        storage.attribute(.webLink, at: index, effectiveRange: nil) as? String
    }
    func buttons() -> [WebLinkButton] {
        editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
        var result: [WebLinkButton] = []
        for row in editor.visibleRows() {
            guard let fragment = row.fragment else { continue }
            for line in fragment.textLineFragments {
                line.enumerateWebLinkButtons(at: row.origin) { result.append($0) }
            }
        }
        return result
    }

    // Keep the arrow in place while extending a host, but never open an earlier prefix.
    try editor.load(Outline().data())
    let typed = "https://www.google.co.kr"
    let incomplete = ["https://www.google.", "https://www.google.c", "https://www.google.co.", "https://www.google.co.k"]
    var prefix = ""
    for character in typed {
        prefix.append(character)
        type(String(character))
        precondition(editor.string == prefix && editor.selectedRange() == NSRange(location: storage.length, length: 0))
        let shown = buttons()
        guard prefix.hasPrefix("https://www.go") else {
            precondition(link(0) == nil && shown.isEmpty)
            continue
        }
        let expected: String? = incomplete.contains(prefix) ? nil : prefix
        let last = storage.length.advanced(by: -1)
        precondition(link(0) == expected && link(last) == expected)
        precondition(storage.attribute(.foregroundColor, at: last, effectiveRange: nil) as? NSColor == NSColor.linkColor)
        precondition(shown.count == 1 && shown[0].href == expected)
        let frame = shown[0].frame
        let point = NSPoint(x: frame.midX, y: frame.midY)
        if let expected {
            precondition(editor.webLinkButton(at: point)?.href == expected)
        } else {
            precondition(!frame.isEmpty && editor.webLinkButton(at: point) == nil)
            precondition(editor.webLink(at: point) == nil && editor.webLinkMenuItems(at: point).isEmpty)
            precondition(storage.attribute(.toolTip, at: 0, effectiveRange: nil) == nil)
        }
    }
    type(" ")
    precondition(link(0) == typed && link(typed.utf16.count) == nil && buttons().map(\.href) == [typed])
    let second = storage.length
    for character in base {
        type(String(character))
        precondition(link(0) == typed)
    }
    precondition(link(second) == base && buttons().map(\.href) == [typed, base])
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    precondition(link(second) == base && buttons().map(\.href) == [typed, base])

    try editor.load(Outline().data())
    for character in typed { type(String(character)) }
    editor.deleteBackward(nil)
    precondition(link(0) == nil && buttons().map(\.href) == [nil])
    type("r")
    precondition(editor.string == typed && link(0) == typed && buttons().map(\.href) == [typed])
    editor.insertNewline(nil)
    let nextRow = NSRange(location: storage.length, length: 0)
    precondition(editor.string == typed + "\n" && editor.selectedRange() == nextRow)
    precondition(buttons().map(\.href) == [typed])
    type("다음")
    precondition(editor.string == typed + "\n다음" && link(nextRow.location) == nil)
    editor.undo(nil)
    precondition(editor.string == typed + "\n" && editor.selectedRange() == nextRow && link(0) == typed)
    for character in typed.dropLast() { type(String(character)) }
    type(" ")
    precondition(link(nextRow.location) == nil && buttons().map(\.href) == [typed])

    try editor.load(Outline().data())
    type("https://e")
    precondition(link(0) == nil)
    type("xample.com")
    precondition(link(0) == base && buttons().map(\.href) == [base])
    type("/docs")
    precondition(link(0) == url && editor.outline.rows[0].runs.isEmpty)
    precondition(editor.selectedRange() == NSRange(location: url.utf16.count, length: 0))
    editor.undo(nil)
    precondition(editor.string == base && link(0) == base)
    editor.redo(nil)
    precondition(editor.string == url && link(0) == url)
    let data = try editor.fileData()
    let saved = try Outline(data: data)
    precondition(saved.rows[0].text == url && saved.rows[0].runs.isEmpty)
    try editor.load(data)
    precondition(link(0) == url)
    editor.selectAll(nil)
    editor.copy(nil)
    precondition(editor.editingPasteboard.string(forType: .string) == url)

    try editor.load(Outline().data())
    type("참조 ().")
    let start = "참조 (".utf16.count
    editor.setSelectedRange(NSRange(location: start, length: 0))
    editor.paste(nil)
    let end = start.advanced(by: url.utf16.count)
    precondition(editor.string == "참조 (\(url))." && link(start) == url && link(end) == nil)
    precondition(storage.attribute(.kern, at: end.advanced(by: -1), effectiveRange: nil) != nil)
    let button = buttons().first!
    let target = NSPoint(x: button.frame.midX, y: button.frame.midY)
    precondition(editor.webLinkButton(at: target)?.href == url)
    let first = editor.commentRect(for: NSRange(location: start, length: 1))!
    let textPoint = NSPoint(x: first.midX, y: first.midY)
    precondition(editor.webLinkButton(at: textPoint) == nil && editor.webLink(at: textPoint)?.absoluteString == url)
    let punctuation = editor.commentRect(for: NSRange(location: end, length: 1))!
    // TextKit can include half of the preceding kern in the punctuation's selection rect.
    let font = storage.attribute(.font, at: end, effectiveRange: nil) as! NSFont
    let glyphWidth = (")" as NSString).size(withAttributes: [.font: font]).width
    precondition(abs(button.frame.maxX - (punctuation.maxX - glyphWidth)) <= 2)
    let rawCaret = editor.presenceCaret(at: end)!
    for x in [rawCaret.minX, button.frame.midX, button.frame.maxX] {
        let rect = rawCaret.offsetBy(dx: x - rawCaret.minX, dy: 0)
        let caret = editor.webLinkCaret(rect, at: end)
        precondition(abs(caret.minX - button.frame.minX) <= 2)
    }
    editor.moveRight(nil)
    precondition(editor.selectedRange().location == end.advanced(by: 1))
    editor.setSelectedRange(NSRange(location: end, length: 0))
    mark("ㅎ")
    precondition(editor.hasMarkedText() && editor.webLinkButton(at: target) == nil)
    type("한")
    precondition(link(start) == URL(string: url + "한")?.absoluteString)
    editor.setSelectedRange(NSRange(location: start, length: "https://".utf16.count))
    type("ftp://")
    precondition(link(start) == nil && buttons().isEmpty)

    // Equal-width adjacent characters have different destinations. A style change
    // inside a single destination must not add an extra button.
    let parts: [WorkspacePart] = [
        .init(type: .text, text: "첫", marks: InlineStyle.bold, href: base),
        .init(type: .text, text: "가", href: base),
        .init(type: .text, text: "가", href: url)
    ]
    try editor.loadWorkspace([WorkspaceRow(depth: 0, content: parts)])
    precondition(buttons().map(\.href) == [base, url])

    // Compare to TextKit's own final character rectangle, independent of our hit test.
    let wrapped = base + String(repeating: "/notes", count: 22)
    try editor.loadWorkspace([WorkspaceRow(depth: 0, content: [.init(type: .text, text: wrapped)])])
    let last = buttons()
    precondition(last.count == 1 && last[0].href == wrapped)
    let glyph = editor.commentRect(for: NSRange(location: wrapped.utf16.count.advanced(by: -1), length: 1))!
    precondition(abs(last[0].frame.minX - glyph.maxX) <= 2 && glyph.minY...glyph.maxY ~= last[0].frame.midY)
    let rows = try editor.workspaceRows()
    precondition(rows[0].content == [.init(type: .text, text: wrapped)])
    editor.selectAll(nil)
    try SelectionFormatting(editor)!.applying(.code, to: editor)
    precondition(link(0) == nil && buttons().isEmpty)
    editor.undo(nil)
    precondition(link(0) == wrapped)
    try SelectionFormatting(editor)!.applying(.row(.code), to: editor)
    precondition(link(0) == nil && buttons().isEmpty)
    try editor.load(Outline().data())
}
