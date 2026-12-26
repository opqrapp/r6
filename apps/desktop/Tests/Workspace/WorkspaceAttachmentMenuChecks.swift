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

    // A short PDF badge occupies only the bottom of a tall image's line.
    try editor.loadWorkspace([media])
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

    editor.isEditable = false
    let context = menu(badge.midX, picture.minY + 2)!
    precondition(context.item(withTitle: "첨부 열기")?.tag == 1)
    precondition(context.item(withTitle: "표시 설정…") == nil)
}
