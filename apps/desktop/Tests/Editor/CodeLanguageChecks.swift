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
    func waitForColor(_ index: Int, excluding previous: NSColor? = nil) async throws {
        for _ in 0..<100 {
            if let current = color(index), current != previous { return }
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
    try await waitForColor(12, excluding: keyword)
    precondition(color(last + 2) == NSColor.purple)
    editor.undo(nil)
    try await waitForColor(0)
    precondition(color(10) == keyword && color(last) == keyword)
    // Restore a keyword and edit a different line before analysis can finish.
    let firstWord = NSRange(location: 0, length: 3)
    editor.setSelectedRange(firstWord)
    type("foo")
    editor.setSelectedRange(firstWord)
    type("let")
    editor.setSelectedRange(NSRange(location: 10, length: 0))
    type("/*")
    try await waitForColor(10, excluding: keyword)
    precondition(color(0) == keyword)
    editor.undo(nil)
    try await waitForColor(0)
    let newID = editor.outline.rows[0].id
    let menu = editor.languageMenu(for: newID)!
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Blood"))
    precondition(editor.outline.rows[0].language == "blood")
    try await waitForColor(0)
    let persisted = try editor.fileData()
    try editor.load(persisted)
    precondition(editor.outline.rows[0].language == "blood")
    try await waitForColor(0)
    try checkFormattingViewport()
    print("코드 언어 메뉴·실행 취소·복사, 한글 조합과 블록별 색상 통과")
}

@MainActor
private func checkFormattingViewport() throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 320),
                          styleMask: .titled, backing: .buffered, defer: false)
    let scroll = NSScrollView(frame: window.contentView!.bounds)
    let view = OutlineEditor(frame: scroll.bounds)
    window.contentView = scroll
    scroll.documentView = view
    window.makeFirstResponder(view)
    let manager = view.textLayoutManager!
    func layout() -> [RowLayout] {
        view.layoutSubtreeIfNeeded()
        manager.textViewportLayoutController.layoutViewport()
        return view.visibleRows()
    }

    let task = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .unchecked),
                                                .init(type: .text, text: "검토")])
    let code = WorkspaceRow(depth: 0, content: [.init(type: .style, style: .code)])
    try view.loadWorkspace([task, code])
    let rows = layout()
    let top = rows[1].top
    precondition(top >= rows[0].bottom && rows[1].languageButton != nil && rows[1].codeCopyButton != nil)
    view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
    view.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    precondition(layout()[1].top == top && view.hasMarkedText())
    view.insertText("한", replacementRange: here)
    precondition(layout()[1].top == top)
    view.deleteBackward(nil)
    precondition(layout()[1].top == top)
    view.moveRowUp(nil)
    precondition(layout()[0].top >= 0 && layout()[0].languageButton != nil)
    view.undo(nil)
    precondition(layout()[1].top == top)

    // A pointer action near the bottom must not jump back to a distant selection.
    var document = (1...40).map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: String($0))]) }
    document.insert(contentsOf: [task, code], at: 24)
    try view.loadWorkspace(document)
    view.scrollRangeToVisible(NSRange(location: view.lines[26].start, length: 0))
    let visible = layout()
    let origin = view.visibleRect.minY
    let selection = view.selectedRange()
    precondition(origin > 0 && visible.contains { $0.index == 25 && $0.languageButton != nil })
    view.toggleTask(at: 24)
    precondition(view.outline.rows[24].style == .checked)
    precondition(view.visibleRect.minY == origin && view.selectedRange() == selection)
    let menu = view.languageMenu(for: view.outline.rows[25].id)!
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Swift"))
    precondition(view.outline.rows[25].language == "swift")
    precondition(view.visibleRect.minY == origin && view.selectedRange() == selection)
    view.undo(nil)
    precondition(view.visibleRect.minY == origin && view.outline.rows[25].language == nil)
}
