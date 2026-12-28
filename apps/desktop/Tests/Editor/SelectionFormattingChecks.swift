import AppKit

@MainActor
func checkSelectionFormatting() throws {
    try checkFormatBar()
    let rows = ["가나다", "접힌 글", "마지막", "제외"].enumerated().map { index, text in
        WorkspaceRow(depth: index == 1 ? 1 : 0, content: [.init(type: .text, text: text)])
    }
    try editor.loadWorkspace(rows)
    editor.collapseRow(nil)
    precondition(editor.lines.map(\.row) == [0, 2, 3])
    let range = NSRange(location: 1, length: editor.lines[2].start - 1)
    editor.setSelectedRange(range)
    let anchor = editor.selectedCommentAnchor
    try SelectionFormatting(editor)!.applying(.row(.heading2), to: editor)
    precondition(editor.outline.rows.map(\.style) == [.heading2, .normal, .heading2, .normal])
    precondition(editor.selectedRange() == range)
    try SelectionFormatting(editor)!.applying(.bold, to: editor)
    precondition(editor.outline.rows.map(\.runs).map(\.count) == [1, 0, 1, 0])
    precondition(editor.outline.rows[0].runs[0].range == NSRange(location: 1, length: 2))
    precondition(editor.outline.rows[2].runs[0].range == NSRange(location: 0, length: 3))
    precondition(editor.selectedCommentAnchor == anchor)
    editor.undo(nil)
    precondition(editor.outline.rows.allSatisfy { $0.runs.isEmpty } && editor.selectedRange() == range)
    editor.undo(nil)
    precondition(editor.outline.rows.allSatisfy { $0.style == .normal })
    editor.redo(nil)
    editor.redo(nil)
    precondition(SelectionFormatting(editor)?.states[.bold] == .on)

    let first = NSRange(location: 0, length: 3)
    editor.setSelectedRange(first)
    precondition(SelectionFormatting(editor)?.states[.bold] == .mixed)
    try SelectionFormatting(editor)!.applying(.bold, to: editor)
    precondition(editor.outline.rows[0].runs[0].range == first)
    try SelectionFormatting(editor)!.applying(.bold, to: editor)
    precondition(editor.outline.rows[0].runs.isEmpty)
    try SelectionFormatting(editor)!.applying(.row(.checked), to: editor)
    precondition(SelectionFormatting(editor)?.states[.strike] == .off)
    try SelectionFormatting(editor)!.applying(.row(.code), to: editor)
    precondition(SelectionFormatting(editor)?.disabled[.link] != nil)
    try SelectionFormatting(editor)!.applying(.bold, to: editor)
    precondition(editor.outline.rows[0].runs.isEmpty)
    editor.setSelectedRanges([NSValue(range: NSRange(location: 0, length: 1)),
                              NSValue(range: NSRange(location: 2, length: 1))], affinity: .downstream,
                             stillSelecting: false)
    precondition(SelectionFormatting(editor) == nil)

    try editor.load(Outline().data())
    type("앞 👩🏽‍💻 뒤")
    let emoji = (editor.string as NSString).range(of: "👩🏽‍💻")
    editor.setSelectedRange(emoji)
    try SelectionFormatting(editor)!.applying(.italic, to: editor)
    try SelectionFormatting(editor)!.applying(.code, to: editor)
    try SelectionFormatting(editor)!.applying(.link, to: editor, href: "https://example.org/notes")
    let runs = editor.outline.rows[0].runs
    let attrs = editor.textStorage!.attributes(at: emoji.location, effectiveRange: nil)
    precondition(attrs[.obliqueness] != nil && attrs[.backgroundColor] != nil)
    precondition(attrs[.underlineStyle] == nil && attrs[.foregroundColor] as? NSColor == NSColor.linkColor)
    precondition(runs.count == 1 && editor.string == "앞 👩🏽‍💻 뒤")
    type("교체")
    precondition(editor.outline.rows[0].runs.isEmpty)
    editor.undo(nil)
    precondition(editor.outline.rows[0].runs == runs && editor.selectedRange() == emoji)
    let data = try editor.fileData()
    try editor.load(data)
    precondition(editor.outline.rows[0].runs == runs)
    editor.setSelectedRange(emoji)
    try SelectionFormatting(editor)!.applying(.link, to: editor, href: nil)
    precondition(editor.outline.rows[0].runs.first?.style.href == nil)
    editor.isEditable = false
    precondition(SelectionFormatting(editor) == nil)
    editor.isEditable = true
    try editor.load(Outline().data())
}

@MainActor
private func checkFormatBar() throws {
    let bounds = NSRect(x: 0, y: 0, width: 520, height: 480)
    let host = NSWindow(contentRect: bounds, styleMask: .titled, backing: .buffered, defer: false)
    host.isReleasedWhenClosed = false
    defer { host.close() }
    let view = OutlineEditor(frame: bounds)
    let body = host.contentView!
    body.addSubview(view.makeScrollView())
    let controller = SelectionFormatController()
    controller.observe(view, in: body)
    host.makeFirstResponder(view)
    let text = "새 글을 작성하고 서식을 비교해 봅시다."
    try view.loadWorkspace([WorkspaceRow(depth: 0, content: [.init(type: .text, text: text)])])
    let range = (text as NSString).range(of: "서식")
    view.setSelectedRange(range)
    view.textLayoutManager?.textViewportLayoutController.layoutViewport()
    controller.reposition()
    let bar = controller.bar
    func button(_ name: String, in root: NSView) -> NSButton? {
        if root.identifier?.rawValue == "selectionFormat." + name { return root as? NSButton }
        for child in root.subviews {
            if let found = button(name, in: child) { return found }
        }
        return nil
    }
    func click(_ name: String) {
        let control = button(name, in: bar)!
        precondition(!control.isHiddenOrHasHiddenAncestor && control.isEnabled)
        control.performClick(nil)
        controller.reposition()
    }
    precondition(!bar.isHidden && !bar.rowsOpen && button("comment", in: bar)!.isHidden)
    precondition(bar.frame.width == 258 && button("rows", in: bar)!.title == "행 서식")
    for name in ["bold", "italic", "strike", "code", "link"] {
        let tool = button(name, in: bar)!
        precondition(!tool.isHiddenOrHasHiddenAncestor && tool.frame.size == NSSize(width: 32, height: 32))
    }
    click("rows")
    bar.layoutSubtreeIfNeeded()
    for heading in 1...6 {
        precondition(button("row.\(heading)", in: bar)!.frame.size == NSSize(width: 32, height: 32))
    }
    let position = bar.frame
    for style: RowStyle in [.heading2, .heading1, .quote, .unchecked, .unchecked] {
        click("row." + String(style.rawValue))
        precondition(view.outline.rows[0].style == style && view.selectedRange() == range)
        precondition(host.firstResponder === view && bar.rowsOpen && bar.frame == position)
    }
    view.undo(nil)
    controller.reposition()
    precondition(view.outline.rows[0].style == .quote && bar.rowsOpen)
    click("strike")
    precondition(bar.rowsOpen && !button("row.11", in: bar)!.isEnabled)
    precondition(view.outline.rows[0].runs.first?.range == range)
    view.cancelOperation(nil)
    precondition(!bar.rowsOpen && !view.isOutlineMode && view.selectedRange() == range)
    click("rows")
    click("link")
    precondition(bar.editingLink && !bar.rowsOpen)
    bar.linkField.currentEditor()?.string = "ftp://example.org"
    click("apply")
    precondition(bar.editingLink && view.outline.rows[0].runs.first?.style.href == nil)
    bar.linkField.currentEditor()?.string = "https://example.org"
    click("apply")
    precondition(!bar.editingLink && bar.rowsOpen && view.selectedRange() == range)
    precondition(view.outline.rows[0].runs.first?.style.href == "https://example.org")
    click("link")
    let unlink = button("unlink", in: bar)!
    precondition(unlink.toolTip == "링크 해제")
    click("unlink")
    precondition(view.outline.rows[0].runs.first?.style.href == nil && view.selectedRange() == range)
    view.setSelectedRange(NSRange(location: 0, length: 0))
    controller.reposition()
    precondition(controller.isHidden && !bar.rowsOpen)

    let address = "https://example.org/notes"
    let destination = "https://other.example.org"
    let sentence = "📎 참조 (\(address))."
    try view.loadWorkspace([WorkspaceRow(depth: 0, content: [.init(type: .text, text: sentence)])])
    view.setSelectedRange((sentence as NSString).range(of: "https://example.org"))
    view.textLayoutManager?.textViewportLayoutController.layoutViewport()
    controller.reposition()
    click("link")
    precondition(bar.linkField.currentEditor()?.string == "" && unlink.isHidden)
    bar.linkField.currentEditor()?.string = destination
    click("apply")
    click("link")
    precondition(unlink.toolTip?.contains(address) == true)
    click("unlink")

    let entire = (sentence as NSString).range(of: address)
    view.setSelectedRange(entire)
    controller.reposition()
    click("link")
    let field = bar.linkField.currentEditor() as! NSTextView
    precondition(field.string == address && unlink.isHidden)
    field.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0),
                        replacementRange: NSRange(location: address.utf16.count, length: 0))
    precondition(field.hasMarkedText())
    click("apply")
    precondition(bar.editingLink && view.outline.rows[0].runs.isEmpty)
    field.unmarkText()
    field.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(!bar.editingLink && host.firstResponder === view && view.selectedRange() == entire)
    precondition(view.outline.rows[0].runs.isEmpty && view.string == sentence)

    click("link")
    bar.linkField.currentEditor()?.string = destination
    click("apply")
    precondition(view.outline.rows[0].runs == [InlineRun(range: entire, style: InlineStyle(href: destination))])
    click("link")
    precondition(bar.linkField.currentEditor()?.string == destination && !unlink.isHidden)
    precondition(unlink.toolTip?.contains(address) == true && unlink.accessibilityLabel() == unlink.toolTip)
    click("unlink")
    precondition(view.outline.rows[0].runs.isEmpty && view.selectedRange() == entire)
    click("link")
    precondition(bar.linkField.currentEditor()?.string == address && unlink.isHidden)
    click("back")
}
