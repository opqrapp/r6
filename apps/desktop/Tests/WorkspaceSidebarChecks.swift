import AppKit

@MainActor
func checkWorkspaceSidebar() throws {
    let view = WorkspaceSidebar(name: "회의")
    let window = NSWindow(contentRect: view.frame, styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    guard let scroll = view.subviews.compactMap({ $0 as? NSScrollView }).first,
          let tree = scroll.documentView as? NSOutlineView else { preconditionFailure("탐색기 누락") }

    let folder = WorkspaceEntry(id: "1", parent: nil, name: "진행 중", kind: .folder)
    let inner = WorkspaceEntry(id: "2", parent: folder.id, name: "회의", kind: .folder)
    let doc = WorkspaceEntry(id: "3", parent: inner.id, name: "안건", kind: .document)
    let file = WorkspaceEntry(id: "4", parent: nil, name: "일정.pdf", kind: .file)
    let entries = [file, doc, inner, folder]
    var action: WorkspaceAction?
    var target: WorkspaceEntry?
    view.onAction = { action = $0; target = $1 }

    view.reload(entries, currentID: doc.id, selectID: doc.id)
    precondition(tree.numberOfRows == entries.count && view.selection == doc)
    tree.collapseItem(tree.item(atRow: 0))
    view.reload(entries, currentID: doc.id, selectID: nil)
    precondition(tree.numberOfRows == 2 && action == nil)
    tree.expandItem(tree.item(atRow: 0))
    precondition(tree.numberOfRows == entries.count && action == nil)
    tree.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
    let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                 windowNumber: window.windowNumber, context: nil, characters: "\r",
                                 charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
    tree.keyDown(with: enter)
    precondition(action == .open && target == doc)

    let row = tree.rect(ofRow: 3)
    let point = tree.convert(NSPoint(x: row.midX, y: row.midY), to: nil)
    let click = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                   clickCount: 1, pressure: 1)!
    let menu = tree.menu(for: click)!
    let link = menu.indexOfItem(withTitle: "최신 파일 링크 삽입")
    precondition(link >= 0 && menu.items[link].isEnabled)
    menu.performActionForItem(at: link)
    precondition(action == .link && target == file && view.selection == doc)

    let moved = WorkspaceEntry(id: doc.id, parent: nil, name: "완료", kind: .document)
    view.reload([moved, file, folder], currentID: moved.id, selectID: nil)
    precondition(view.selection == moved)
    view.reload([], currentID: nil, selectID: nil)
    precondition(view.selection == nil && tree.numberOfRows == 0)
    window.setContentSize(NSSize(width: 180, height: 450))
    view.layoutSubtreeIfNeeded()
    let nested = (0..<16).map { i in
        WorkspaceEntry(id: "folder\(i)", parent: i == 0 ? nil : "folder\(i-1)", name: "폴더 \(i)", kind: .folder)
    }
    for style in [NSScroller.Style.legacy, .overlay] {
        scroll.scrollerStyle = style
        view.reload(nested, currentID: nil, selectID: nested.last!.id)
        view.layoutSubtreeIfNeeded()
        let visible = tree.frameOfCell(atColumn: 0, row: 15).intersection(scroll.documentVisibleRect)
        precondition(view.selection == nested.last && visible.width >= 100)
        tree.collapseItem(tree.item(atRow: 0))
        view.layoutSubtreeIfNeeded()
        precondition(scroll.documentVisibleRect.minX == 0 && tree.numberOfRows == 1)
    }
    print("워크스페이스 탐색기 접기 유지, 문서 선택, 파일 메뉴 통과")
}
