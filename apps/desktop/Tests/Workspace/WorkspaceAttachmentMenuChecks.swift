import AppKit

@MainActor
func checkWorkspaceAttachmentMenu(_ editor: OutlineEditor, window: NSWindow) throws {
    let image = WorkspacePart(type: .image, assetID: "picture", name: "사진.png")
    let pdf = WorkspacePart(type: .file, assetID: "guide", name: "안내.pdf")
    let media = WorkspaceRow(depth: 0, content: [image, pdf])
    var opened: WorkspacePart?
    editor.onOpenPart = { opened = $0 }
    defer {
        editor.onOpenPart = nil
        editor.isEditable = true
    }

    func box(_ index: Int) -> NSRect {
        editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
        return editor.firstRect(forCharacterRange: NSRange(location: index, length: 1), actualRange: nil)
    }
    func menu(_ x: CGFloat, _ y: CGFloat) -> NSMenu? {
        let point = window.convertPoint(fromScreen: NSPoint(x: x, y: y))
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                                       timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                       eventNumber: 1, clickCount: 1, pressure: 1)!
        return editor.menu(for: event)
    }

    // Committing a CRLF mark shifts every following attachment by one UTF-16 unit.
    let code = WorkspacePart(type: .style, style: .code, language: "swift")
    for header in [WorkspaceRow(depth: 0, content: []), WorkspaceRow(depth: 0, content: [code])] {
        try editor.loadWorkspace([header, media])
        let input = "한\r\n글"
        editor.setMarkedText(input, selectedRange: NSRange(location: input.utf16.count, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        let target = box((editor.string as NSString).range(of: "\u{fffc}").location)
        let context = menu(target.midX, target.midY)!
        let index = (editor.string as NSString).range(of: "\u{fffc}").location
        precondition(!editor.hasMarkedText() && context.item(withTitle: "표시 설정…")?.tag == index)
        opened = nil
        context.performActionForItem(at: context.indexOfItem(withTitle: "첨부 열기"))
        precondition(opened == image)
    }

    try editor.loadWorkspace([media])
    let missing = editor.imageMenu(at: 0, part: image)
    precondition(missing.item(withTitle: "이미지 복사")?.isEnabled == false)
    precondition(missing.item(withTitle: "사본 저장…")?.isEnabled == false)
    // Reusing the index and image bytes in another document must invalidate the original menu.
    try editor.loadWorkspace([media])
    opened = nil
    missing.performActionForItem(at: missing.indexOfItem(withTitle: "첨부 열기"))
    missing.performActionForItem(at: missing.indexOfItem(withTitle: "너비 조절…"))
    precondition(opened == nil && editor.inlinePanel == nil)

    // A short PDF badge occupies only the bottom of a tall image's line.
    let storage = editor.textStorage!
    let photo = NSTextAttachment()
    photo.image = (storage.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)?.image
    photo.bounds = NSRect(x: 0, y: -5, width: 120, height: 160)
    storage.addAttribute(.attachment, value: photo, range: NSRange(location: 0, length: 1))
    let picture = box(0)
    let badge = box(1)
    precondition(picture.height > 100)
    precondition(menu(picture.midX, picture.maxY - 2)?.item(withTitle: "첨부 열기")?.tag == 0)
    precondition(menu(picture.midX, picture.minY + 2)?.item(withTitle: "첨부 열기")?.tag == 0)
    let blank = window.convertPoint(fromScreen: NSPoint(x: badge.midX, y: picture.midY))
    precondition(editor.attachment(at: editor.convert(blank, from: nil)) == nil)
    precondition(menu(badge.midX, picture.minY + 2)?.item(withTitle: "첨부 열기")?.tag == 1)

    let editable = menu(badge.midX, picture.minY + 2)!
    let display = editable.indexOfItem(withTitle: "표시 설정…")
    editable.performActionForItem(at: display)
    guard let form = editor.inlinePanel?.form as? AttachmentDisplayEditor else {
        throw WorkspaceIssue("첨부 옆에 표시 편집기가 없습니다.")
    }
    window.contentView?.layoutSubtreeIfNeeded()
    precondition(form.name.stringValue == pdf.name && form.name.currentEditor() === window.firstResponder)
    precondition(editor.visibleRect.contains(editor.inlinePanel!.frame))
    form.name.stringValue = "안내문"
    form.width.stringValue = "481"
    form.caption.stringValue = "첫 번째"
    form.submit()
    let unchanged = try editor.workspaceRows()
    precondition(unchanged == [media] && editor.inlinePanel?.form === form)
    form.width.stringValue = "128"
    (form.name.currentEditor() as? NSTextView)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    let updated = try editor.workspaceRows()
    let revised = WorkspacePart(type: .file, assetID: "guide", name: "안내문", width: 128, caption: "첫 번째")
    precondition(updated[0].content == [image, revised] && editor.inlinePanel == nil)
    editor.undo(nil)
    let restored = try editor.workspaceRows()
    precondition(restored == [media])
    editable.performActionForItem(at: display)
    guard let stale = editor.inlinePanel?.form as? AttachmentDisplayEditor else {
        throw WorkspaceIssue("첨부 편집기를 다시 열 수 없습니다.")
    }
    stale.name.stringValue = "변경 금지"
    let replacement = WorkspaceRow(depth: 0, content: media.content)
    try editor.loadWorkspace([replacement])
    stale.submit()
    let untouched = try editor.workspaceRows()
    precondition(untouched == [replacement])
    (stale.name.currentEditor() as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    precondition(editor.inlinePanel == nil && window.firstResponder === editor)
    try editor.loadWorkspace([media])
    let restoredBadge = box(1)
    editor.isEditable = false
    let context = menu(restoredBadge.midX, restoredBadge.midY)!
    precondition(context.item(withTitle: "첨부 열기")?.tag == 1)
    precondition(context.item(withTitle: "표시 설정…") == nil)
}
