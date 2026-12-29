import AppKit

@MainActor
func chooseLinkScope(_ bar: SelectionFormatBar, whole: Bool) {
    let menu = bar.linkScopeMenu()
    precondition(menu.items.map(\.title) == ["링크 전체 주소 편집…", "선택한 글자에만 링크 적용…"])
    menu.performActionForItem(at: whole ? 0 : 1)
    precondition(bar.editingLink)
}

@MainActor
func checkWebLinkEditing(_ view: OutlineEditor, controller: SelectionFormatController, host: NSWindow) throws {
    let old = "https://example.org/v1"
    let new = "https://example.org/v2"
    let raw = "www.example.org/자료"
    let rows = [
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "참고 (\(raw)).")]),
        WorkspaceRow(depth: 0, content: [
            .init(type: .text, text: "새 "),
            .init(type: .text, text: "기획", marks: InlineStyle.bold, href: old),
            .init(type: .text, text: "안", href: old),
            .init(type: .text, text: "일정", href: new)
        ])
    ]
    let bar = controller.bar
    let command = WebLinkCommands.edit.current.menuItem(action: #selector(OutlineEditor.editWebLink(_:)))
    func place(_ range: NSRange) {
        view.setSelectedRange(range)
        view.textLayoutManager?.textViewportLayoutController.layoutViewport()
        controller.reposition()
    }
    func addressField(_ address: String) -> NSTextView {
        controller.reposition()
        let input = bar.linkField.currentEditor() as! NSTextView
        precondition(bar.editingLink && host.firstResponder === input)
        precondition(input.string == address && input.selectedRange() == NSRange(0..<address.utf16.count))
        return input
    }
    func submit(_ field: NSTextView, _ value: String) {
        field.string = value
        field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        controller.reposition()
    }
    func cancel(_ field: NSTextView) {
        field.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        controller.reposition()
        precondition(!bar.editingLink && host.firstResponder === view && controller.linkHighlight == nil)
    }

    // An unfinished suffix cannot expose the previous host through the context menu or ⌘L.
    try view.load(Outline().data())
    let typed = "https://www.google.co.kr"
    for character in typed {
        view.insertText(String(character), replacementRange: here)
        guard view.string.hasSuffix(".co.") || view.string.hasSuffix(".co.k") else { continue }
        view.textLayoutManager?.textViewportLayoutController.layoutViewport()
        let glyph = view.commentRect(for: NSRange(0..<1))!
        let point = NSPoint(x: glyph.midX, y: glyph.midY)
        precondition(view.webLink(at: point) == nil && view.webLinkMenuItems(at: point).isEmpty)
        precondition(!view.validateUserInterfaceItem(command) && !view.canEditWebLink(at: 0))
        view.editWebLink(command)
        precondition(!bar.editingLink && view.webLink(at: point) == nil)
    }
    let endOfURL = view.selectedRange()
    precondition(view.validateUserInterfaceItem(command) && view.canEditWebLink(at: 0))
    view.textLayoutManager?.textViewportLayoutController.layoutViewport()
    let firstGlyph = view.commentRect(for: NSRange(0..<1))!
    let point = NSPoint(x: firstGlyph.midX, y: firstGlyph.midY)
    precondition(view.webLink(at: point)?.absoluteString == typed)
    precondition(view.webLinkMenuItems(at: point).count == 2 && view.selectedRange() == endOfURL)
    view.editWebLink(command)
    cancel(addressField(typed))
    precondition(view.canEditWebLink(at: 0) && view.selectedRange() == endOfURL)

    try view.loadWorkspace(rows)
    let text = view.string as NSString
    let entire = text.range(of: "기획안")
    let part = text.range(of: "기획")
    let caret = NSRange(location: NSMaxRange(part), length: 0)
    place(caret)
    precondition(controller.isHidden && view.validateUserInterfaceItem(command))
    view.editWebLink(command)
    let input = addressField(old)
    precondition(view.selectedRange() == caret && controller.linkHighlight == entire)
    let width = bar.frame.width
    input.string = old + String(repeating: "/한글", count: 80)
    input.didChangeText()
    precondition(bar.frame.width > width && bar.frame.width <= 760 && host.firstResponder === input)
    input.string = old
    input.didChangeText()
    precondition(bar.frame.width == width && controller.linkHighlight == entire)
    let original = view.outline
    submit(input, "ftp://example.org")
    precondition(view.outline === original && host.firstResponder === input && bar.editingLink)
    submit(input, new + "/notes")
    precondition(!bar.editingLink && view.selectedRange() == caret && host.firstResponder === view)
    let runs = view.outline.rows[1].runs
    precondition(runs.map(\.style.href) == [new + "/notes", new + "/notes", new])
    precondition(runs.map(\.style.marks) == [InlineStyle.bold, 0, 0] && view.string == text as String)
    view.undo(nil)
    precondition(view.selectedRange() == caret && view.outline.rows[1].runs.first?.style.href == old)

    place(part)
    precondition(SelectionFormatting(view)!.offersLinkChoices(in: view))
    chooseLinkScope(bar, whole: true)
    cancel(addressField(old))
    precondition(view.selectedRange() == part)
    place(NSRange(location: NSMaxRange(entire), length: 0))
    view.editWebLink(command)
    precondition(!bar.editingLink)

    let automatic = text.range(of: raw)
    let other = NSRange(location: automatic.location.advanced(by: 2), length: 0)
    place(other)
    try checkContextLink(view, controller: controller, host: host, range: entire, address: old)
    place(other)
    view.editWebLink(command)
    let draft = addressField(raw)
    precondition(bar.frame.height == SelectionFormatPlacement.height)
    submit(draft, "ftp://example.org")
    precondition(bar.frame.height > SelectionFormatPlacement.height && host.firstResponder === draft)
    draft.string = "www.example.org/초안"
    draft.didChangeText()
    precondition(bar.frame.height == SelectionFormatPlacement.height && host.firstResponder === draft)
    host.makeFirstResponder(view)
    controller.reposition()
    view.editWebLink(command)
    cancel(addressField("www.example.org/초안"))
    precondition(view.selectedRange() == other && view.string == text as String)
    view.editWebLink(command)
    let changed = "www.example.org/자료/수정"
    var replaced: NSRange?
    view.onWorkspaceChange = { replaced = $0.replacedRange }
    defer { view.onWorkspaceChange = nil }
    submit(addressField(raw), changed)
    precondition(view.outline.rows[0].text == "참고 (\(changed))." && view.outline.rows[0].runs.isEmpty)
    precondition(replaced == NSRange(location: NSMaxRange(automatic), length: 0))
    let end = NSMaxRange((view.string as NSString).range(of: changed))
    precondition(view.selectedRange() == NSRange(location: end, length: 0))
    view.undo(nil)
    precondition(view.selectedRange() == other && view.string == text as String)
    precondition(replaced == NSRange(location: NSMaxRange(automatic), length: "/수정".utf16.count))
    place(caret)
    view.editWebLink(command)
    _ = addressField(old)
    view.isEditable = false
    precondition(!view.validateUserInterfaceItem(command) && bar.onLink?(new) != nil)
    precondition(view.outline.rows[1].runs.first?.style.href == old)
    controller.dismiss()
    view.isEditable = true
}

@MainActor
private func checkContextLink(_ view: OutlineEditor, controller: SelectionFormatController, host: NSWindow,
                              range: NSRange, address: String) throws {
    let original = view.selectedRange()
    let first = view.commentRect(for: NSRange(location: range.location, length: 1))!
    let row = view.visibleRows().first { $0.index == 1 }!
    var arrow: NSRect?
    for line in row.fragment!.textLineFragments {
        line.enumerateWebLinkButtons(at: row.origin) { if $0.href == address { arrow = $0.frame } }
    }
    for rect in [first, arrow!] {
        let point = NSPoint(x: rect.midX, y: rect.midY)
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(point, to: nil),
                                       modifierFlags: [], timestamp: 0, windowNumber: host.windowNumber,
                                       context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        let menu = view.menu(for: event)!
        let item = menu.item(withTitle: WebLinkCommands.edit.title)!
        precondition(view.validateUserInterfaceItem(menu.item(withTitle: "링크 해제")!))
        precondition(view.validateUserInterfaceItem(item))
        view.editWebLink(item)
        let input = controller.bar.linkField.currentEditor() as! NSTextView
        precondition(controller.linkHighlight == range && input.string == address)
        input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        precondition(view.selectedRange() == original && host.firstResponder === view)
    }
    let items = view.webLinkMenuItems(at: NSPoint(x: first.midX, y: first.midY))
    precondition(items.map(\.title) == [WebLinkCommands.edit.title, "링크 해제"])
    view.unlinkWebLink(items[1])
    precondition(view.selectedRange() == original && !view.canEditWebLink(at: range.location))
    precondition(view.outline.rows[1].runs.first?.style == InlineStyle(marks: InlineStyle.bold))
    precondition(view.outline.rows[1].runs.last?.style.href != nil)
    view.undo(nil)
    precondition(view.selectedRange() == original && view.canEditWebLink(at: range.location))
    try view.loadWorkspace(view.workspaceRows())
    precondition(items.allSatisfy { !view.validateUserInterfaceItem($0) })
    view.editWebLink(items[0])
    view.unlinkWebLink(items[1])
    precondition(!controller.bar.editingLink && view.canEditWebLink(at: range.location))
}
