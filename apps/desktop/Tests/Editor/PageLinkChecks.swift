import AppKit

@MainActor
func checkPageLinks(_ editor: OutlineEditor, window: NSWindow) throws {
    let page = WorkspacePart(type: .link, fileID: "page", name: "새 페이지")
    let file = WorkspacePart(type: .link, fileID: "file", name: "제품.pdf")
    let row = WorkspaceRow(depth: 0, content: [page, file])
    var opened: [WorkspacePart] = []
    editor.onOpenPart = { opened.append($0) }
    defer {
        editor.onOpenPart = nil
        editor.isEditable = true
    }
    try editor.loadWorkspace([row])
    let storage = editor.textStorage!
    func image(at index: Int) -> NSImage? {
        (storage.attribute(.attachment, at: index, effectiveRange: nil) as? NSTextAttachment)?.image
    }
    func event(at index: Int, type: NSEvent.EventType) -> NSEvent {
        editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
        let range = NSRange(location: index, length: 1)
        let box = editor.firstRect(forCharacterRange: range, actualRange: nil)
        let point = window.convertPoint(fromScreen: NSPoint(x: box.midX, y: box.midY))
        return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                 windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                 clickCount: 1, pressure: 1)!
    }

    editor.refreshPageTitles(["page": "기술 설계"])
    let first = image(at: 0)!
    precondition(first.accessibilityDescription?.contains("기술 설계") == true)
    precondition(editor.menu(for: event(at: 0, type: .rightMouseDown))?.items.map(\.title) == ["페이지 열기"])
    precondition(editor.menu(for: event(at: 1, type: .rightMouseDown))?.item(withTitle: "표시 설정…") != nil)
    let selection = NSRange(location: 0, length: 1)
    editor.setSelectedRange(selection)
    editor.refreshPageTitles(["page": "기술 설계 개정판"])
    precondition(editor.selectedRange() == selection && editor.string == "\u{fffc}\u{fffc}")
    precondition(image(at: 0)!.size.width > first.size.width)
    editor.copy(nil)
    precondition(editor.editingPasteboard.string(forType: .string) == "[기술 설계 개정판]")
    let rows = try editor.workspaceRows()
    precondition(rows == [row])

    // Full replacements from sync and shared undo rebuild the attachment token table.
    let content = WorkspaceContent()
    let tree = try content.load([row])
    editor.present(tree, at: .init(tree.rows[0].id, 0), refreshing: content)
    precondition(image(at: 0)?.accessibilityDescription?.contains("기술 설계 개정판") == true)
    editor.isEditable = false
    NSCursor.iBeam.set()
    editor.mouseMoved(with: event(at: 0, type: .mouseMoved))
    precondition(NSCursor.current === NSCursor.pointingHand)
    editor.mouseDown(with: event(at: 0, type: .leftMouseDown))
    precondition(opened == [page])
    editor.refreshPageTitles([:])
    precondition(image(at: 0)?.accessibilityDescription == page.name)
    print("페이지 링크 제목 갱신, 복사, 읽기 전용 클릭, 파일 링크 구분 통과")
}
