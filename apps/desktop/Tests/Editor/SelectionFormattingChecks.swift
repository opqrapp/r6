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
    host.center()
    host.orderFront(nil)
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
    func click(_ name: String, in root: NSView? = nil) {
        let control = button(name, in: root ?? bar)!
        precondition(!control.isHiddenOrHasHiddenAncestor && control.isEnabled)
        control.performClick(nil)
        controller.reposition()
    }
    func recent(_ style: RowStyle) -> NSButton? {
        guard let control = button("recent.\(style.rawValue)", in: bar),
              !control.isHiddenOrHasHiddenAncestor else { return nil }
        return control
    }
    func rect(_ button: NSButton) -> NSRect {
        button.convert(button.bounds, to: bar)
    }
    func checkRecent(_ expected: [RowStyle]) {
        let visible = RowStyle.allCases.filter { recent($0) != nil }
        precondition(visible.sorted { rect(recent($0)!).minX < rect(recent($1)!).minX } == expected)
        if let last = expected.last {
            precondition(rect(recent(last)!).maxX <= rect(button("rows", in: bar)!).minX)
        }
    }
    precondition(!bar.isHidden && !bar.rowsOpen && button("comment", in: bar)!.isHidden)
    let menu = button("rows", in: bar)!
    precondition(menu.title.isEmpty && menu.image != nil && menu.accessibilityLabel() == "행 서식")
    precondition(menu.frame.size == NSSize(width: 48, height: 36))
    checkRecent([])
    for name in ["bold", "italic", "strike", "code", "link"] {
        let tool = button(name, in: bar)!
        precondition(!tool.isHiddenOrHasHiddenAncestor && tool.frame.size == NSSize(width: 36, height: 36))
        precondition(tool.frame.maxX <= menu.frame.minX)
    }
    controller.canComment = true
    controller.reposition()
    let comment = button("comment", in: bar)!
    precondition(!comment.isHidden && comment.title.isEmpty && comment.image != nil)
    precondition(comment.toolTip == "댓글 추가 (⇧⌘M)" && comment.accessibilityLabel() == comment.toolTip)
    precondition(button("link", in: bar)!.frame.maxX <= comment.frame.minX && comment.frame.maxX <= menu.frame.minX)
    click("rows")
    let popover = bar.rowPopover
    precondition(popover.isShown && bar.rowsOpen && host.firstResponder === view)
    let detail = popover.contentViewController as! SettingsDetail
    detail.view.layoutSubtreeIfNeeded()
    let rows = detail.body as! SelectionFormatRowMenu
    precondition(rows.window != nil && rows.window !== host && rows.subviews.count == RowStyle.allCases.count)
    precondition(rows.frame.minX == 16 && rows.frame.maxX == popover.contentSize.width - 16)
    func rowButton(_ style: RowStyle) -> NSButton {
        button("row.\(style.rawValue)", in: rows)!
    }
    let menuRows: [[RowStyle]] = [
        [.normal, .quote, .code],
        [.heading1, .heading2, .heading3, .heading4, .heading5, .heading6],
        [.numbered, .unchecked, .checked]
    ]
    var extent = NSRect.null
    for styles in menuRows {
        let first = rowButton(styles[0])
        var x: CGFloat = 0
        for style in styles {
            let item = rowButton(style)
            precondition(item.frame.minX == x && item.frame.minY == first.frame.minY)
            precondition(item.frame.height == 36 && item.alignment == .center)
            if styles[0] == .heading1 {
                precondition(item.frame.width == 36)
            } else {
                precondition(item.imagePosition == .imageLeading && item.imageHugsTitle)
            }
            extent = extent.union(item.frame)
            x = item.frame.maxX
        }
    }
    precondition(extent == rows.bounds)
    precondition(rowButton(.code).frame.width > rowButton(.normal).frame.width)
    precondition(rowButton(.numbered).frame.width > rowButton(.checked).frame.width)
    let heading = rowButton(.heading2)
    let position = heading.convert(heading.bounds, to: nil)
    let menuPosition = menu.convert(menu.bounds, to: nil)
    let choices: [(RowStyle, [RowStyle])] = [
        (.heading2, [.heading2]), (.heading1, [.heading1, .heading2]),
        (.quote, [.quote, .heading1]), (.unchecked, [.unchecked, .quote]), (.unchecked, [.unchecked, .quote])
    ]
    for (style, expected) in choices {
        rowButton(style).performClick(nil)
        // The action itself must update the bar, before the next layout pass or Escape.
        checkRecent(expected)
        precondition(recent(style)?.state == .on)
        controller.reposition()
        precondition(view.outline.rows[0].style == style && view.selectedRange() == range)
        precondition(host.firstResponder === view && bar.rowsOpen && popover.isShown)
        precondition(heading.convert(heading.bounds, to: nil) == position)
        precondition(menu.convert(menu.bounds, to: nil) == menuPosition)
        checkRecent(expected)
    }
    view.undo(nil)
    controller.reposition()
    precondition(view.outline.rows[0].style == .quote && bar.rowsOpen)
    checkRecent([.unchecked, .quote])
    click("strike")
    precondition(bar.rowsOpen && !rowButton(.code).isEnabled)
    precondition(view.outline.rows[0].runs.first?.range == range)
    view.cancelOperation(nil)
    controller.reposition()
    precondition(!popover.isShown && !bar.rowsOpen && !view.isOutlineMode && view.selectedRange() == range)
    checkRecent([.unchecked, .quote])
    precondition(rect(comment).maxX <= rect(recent(.unchecked)!).minX)
    // Explicitly reselecting the current style updates history without editing the document.
    let original = view.outline
    click("recent.\(RowStyle.quote.rawValue)")
    precondition(view.outline === original && host.firstResponder === view && view.selectedRange() == range)
    checkRecent([.unchecked, .quote])
    let other = (text as NSString).range(of: "비교")
    view.setSelectedRange(other)
    controller.reposition()
    checkRecent([.quote, .unchecked])
    click("recent.\(RowStyle.unchecked.rawValue)")
    precondition(view.outline.rows[0].style == .unchecked && view.selectedRange() == other)
    precondition(host.firstResponder === view && !bar.rowsOpen)
    checkRecent([.quote, .unchecked])
    view.setSelectedRange(range)
    controller.reposition()
    checkRecent([.unchecked, .quote])

    click("strike")
    click("rows")
    click("row.\(RowStyle.code.rawValue)", in: rows)
    checkRecent([.code, .unchecked])
    click("row.\(RowStyle.quote.rawValue)", in: rows)
    checkRecent([.quote, .code])
    click("rows")
    checkRecent([.quote, .code])
    click("strike")
    click("rows")
    precondition(!recent(.code)!.isEnabled && recent(.code)!.toolTip == rowButton(.code).toolTip)
    click("link")
    precondition(bar.editingLink && !bar.rowsOpen && !popover.isShown)
    bar.linkField.currentEditor()?.string = "ftp://example.org"
    click("apply")
    precondition(bar.editingLink && view.outline.rows[0].runs.first?.style.href == nil)
    bar.linkField.currentEditor()?.string = "https://example.org"
    click("apply")
    precondition(!bar.editingLink && bar.rowsOpen && popover.isShown && view.selectedRange() == range)
    precondition(host.firstResponder === view)
    precondition(view.outline.rows[0].runs.first?.style.href == "https://example.org")
    click("link")
    let unlink = button("unlink", in: bar)!
    precondition(unlink.toolTip == "링크 해제" && unlink.title == "링크 해제")
    click("unlink")
    precondition(view.outline.rows[0].runs.first?.style.href == nil && view.selectedRange() == range)
    precondition(popover.isShown)
    popover.performClose(nil)
    precondition(!popover.isShown && !bar.rowsOpen && view.selectedRange() == range)
    click("rows")
    view.setSelectedRange(NSRange(location: 0, length: 0))
    controller.reposition()
    precondition(controller.isHidden && !bar.rowsOpen && !popover.isShown)

    let address = "https://example.org/notes"
    let destination = "https://other.example.org"
    let sentence = "📎 참조 (\(address))."
    try view.loadWorkspace([WorkspaceRow(depth: 0, content: [.init(type: .text, text: sentence)])])
    view.setSelectedRange((sentence as NSString).range(of: "https://example.org"))
    view.textLayoutManager?.textViewportLayoutController.layoutViewport()
    controller.reposition()
    chooseLinkScope(bar, whole: false)
    precondition(bar.linkField.currentEditor()?.string == "" && unlink.isHidden)
    bar.linkField.currentEditor()?.string = destination
    click("apply")
    click("link")
    precondition(unlink.toolTip == "링크 해제" && !unlink.isHidden)
    click("unlink")
    precondition(view.string == sentence && !view.canEditWebLink(at: view.selectedRange().location))
    view.undo(nil)
    view.undo(nil)

    let entire = (sentence as NSString).range(of: address)
    view.setSelectedRange(entire)
    controller.reposition()
    chooseLinkScope(bar, whole: true)
    precondition(!unlink.isHidden && bar.linkField.currentEditor()?.string == address)
    click("unlink")
    precondition(view.string == sentence && !view.canEditWebLink(at: entire.location))
    precondition(view.selectedRange() == entire && host.firstResponder === view)
    view.undo(nil)
    controller.reposition()
    precondition(view.canEditWebLink(at: entire.location))
    chooseLinkScope(bar, whole: false)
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

    chooseLinkScope(bar, whole: false)
    bar.linkField.currentEditor()?.string = destination
    click("apply")
    precondition(view.outline.rows[0].runs == [InlineRun(range: entire, style: InlineStyle(href: destination))])
    click("link")
    precondition(bar.linkField.currentEditor()?.string == destination && !unlink.isHidden)
    precondition(unlink.accessibilityLabel() == "링크 해제")
    click("unlink")
    precondition(view.outline.rows[0].runs == [InlineRun(range: entire, style: InlineStyle(marks: InlineStyle.noAutoLink))])
    precondition(view.selectedRange() == entire && !view.canEditWebLink(at: entire.location))
    precondition(SelectionFormatting(view)?.disabled[.row(.code)] == nil)
    click("link")
    precondition(bar.linkField.currentEditor()?.string == address && unlink.isHidden)
    click("back")
    try checkWebLinkEditing(view, controller: controller, host: host)
}
