import AppKit

@MainActor
func checkCodeLanguage() async throws {
    let (tree, _) = try Outline().editing(.replace, 0...0, "소개\nlet a = 1\ndef hello():")!
    try tree.setStyle(.code, at: 1)
    try tree.setStyle(.code, at: 2)
    try tree.setLanguage("python", at: 2)
    try editor.load(tree.data())
    let id = tree.rows[1].id
    let manager = editor.textLayoutManager!
    let selected = NSRange(location: editor.lines[1].start, length: 3)
    editor.setSelectedRange(selected)
    manager.textViewportLayoutController.layoutViewport()
    let layout = editor.visibleRows()[1]
    guard let button = layout.languageButton, let copy = layout.codeCopyButton else {
        preconditionFailure("코드 헤더가 표시되지 않음")
    }
    precondition(button.maxY <= layout.first.minY && !button.intersects(copy))
    func choose(_ title: String) {
        let menu = editor.languageMenu(for: id)!
        let index = menu.indexOfItem(withTitle: title)
        precondition(index >= 0)
        menu.performActionForItem(at: index)
        precondition(editor.languageMenu(for: id)?.item(withTitle: title)?.state == .on)
    }
    func color(_ index: Int) -> NSColor? {
        let location = manager.location(manager.documentRange.location, offsetBy: index)!
        var result: NSColor?
        manager.enumerateRenderingAttributes(from: location, reverse: false) { _, attrs, range in
            if range.contains(location) { result = attrs[.foregroundColor] as? NSColor }
            return false
        }
        return result
    }
    func waitForColor(_ index: Int) async throws {
        for _ in 0..<100 {
            if color(index) != nil { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        preconditionFailure("구문 색상이 표시되지 않음 \(index)")
    }

    choose("Swift")
    let saved = try editor.fileData()
    precondition(editor.outline.rows.map(\.language) == [nil, "swift", "python"])
    try await waitForColor(selected.location)
    try await waitForColor(editor.lines[2].start)
    precondition(editor.selectedRange() == selected && color(0) == nil)
    let stored = editor.textStorage?.attribute(.foregroundColor, at: selected.location, effectiveRange: nil)
    precondition(stored as? NSColor == NSColor.textColor)
    try editor.verifySaved(saved)

    choose("일반 텍스트")
    precondition(color(selected.location) == nil && color(editor.lines[2].start) != nil)
    editor.undo(nil)
    try editor.verifySaved(saved)
    editor.redo(nil)
    precondition(editor.outline.rows[1].language == nil)
    choose("Python")
    choose("Swift")
    editor.setSelectedRange(NSRange(location: selected.location, length: 0))
    mark("ㅎ")
    mark("한")
    try await Task.sleep(for: .milliseconds(100))
    precondition(editor.hasMarkedText())
    type("한 ")
    try await waitForColor(selected.location + 2)
    precondition(color(selected.location) == nil && editor.outline.rows[1].text == "한 let a = 1")
    editor.undo(nil)
    try editor.verifySaved(saved)
    editor.selectAll(nil)
    editor.copy(nil)
    try editor.load(Outline().data())
    editor.paste(nil)
    try editor.verifySaved(saved)
    try await waitForColor(selected.location)
    // A regular keystroke should keep the rendering attributes of unaffected lines.
    let block = try Outline()
    try block.setStyle(.code, at: 0)
    try block.setLanguage("swift", at: 0)
    try block.setText("let a = 1\nlet b = 2\n*/\nlet c = 3".codeLines, at: 0)
    try editor.load(block.data())
    try await waitForColor(0)
    let keyword = color(0)!
    let last = (editor.string as NSString).range(of: "let c").location
    let begin = manager.location(manager.documentRange.location, offsetBy: last)!
    let end = manager.location(begin, offsetBy: 3)!
    manager.addRenderingAttribute(.foregroundColor, value: NSColor.purple,
                                  for: NSTextRange(location: begin, end: end)!)
    type("/*")
    for _ in 0..<100 {
        if let current = color(12), current != keyword { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    precondition(color(12) != nil && color(12) != keyword && color(last + 2) == NSColor.purple)
    editor.undo(nil)
    try await waitForColor(0)
    precondition(color(10) == keyword && color(last) == keyword)
    let newID = editor.outline.rows[0].id
    let menu = editor.languageMenu(for: newID)!
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Blood"))
    precondition(editor.outline.rows[0].language == "blood")
    try await waitForColor(0)
    let persisted = try editor.fileData()
    try editor.load(persisted)
    precondition(editor.outline.rows[0].language == "blood")
    try await waitForColor(0)
    print("코드 언어 메뉴·실행 취소·복사, 한글 조합과 블록별 색상 통과")
}
