import AppKit

@MainActor
func checkWorkspaceSidebar() throws {
    checkSidebarSpaces()
    checkSidebarKeyboard()
    checkSidebarEditing()
    checkExplorerMenuTargets()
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
    var selectionChanges = 0
    view.onSelect = { selectionChanges += 1 }
    view.onAction = { action = $0; target = $1 }

    view.reload(entries, currentID: doc.id, selectID: doc.id)
    precondition(tree.numberOfRows == entries.count && view.selection == doc)
    precondition(selectionChanges == 0)
    precondition(view.contextMenu(row: 2).item(withTitle: "새 문서…") == nil)
    var pinned: WorkspaceEntry?
    view.isPinned = { $0 == pinned?.id }
    for title in ["즐겨찾기에 추가", "즐겨찾기에서 제거"] {
        let menu = view.contextMenu(row: 2)
        let pin = menu.indexOfItem(withTitle: title)
        precondition(pin >= 0 && menu.items[pin].isEnabled)
        menu.performActionForItem(at: pin)
        precondition(action == .togglePin && target == doc)
        pinned = pinned == nil ? target : nil
    }
    let add = view.contextMenu(row: 1)
    add.performActionForItem(at: add.indexOfItem(withTitle: "새 문서…"))
    precondition(action == .newDocument && target == inner && view.selection == doc)
    action = nil
    precondition(view.contextMenu(row: 0).item(withTitle: "즐겨찾기에 추가") == nil)
    precondition(view.contextMenu(row: 3).item(withTitle: "즐겨찾기에 추가") == nil)
    checkSidebarDrops(view, tree: tree, folder: folder, inner: inner, doc: doc, file: file)
    precondition(tree.rowHeight == 22 && tree.indentationPerLevel == 10)
    precondition(tree.frameOfCell(atColumn: 0, row: 0).minX == 25)
    precondition(tree.frameOfCell(atColumn: 0, row: 1).minX == 35)
    precondition(tree.frameOfCell(atColumn: 0, row: 2).minX == 45)
    precondition(tree.frameOfCell(atColumn: 0, row: 3).minX == 25)
    precondition(tree.frameOfOutlineCell(atRow: 2).isEmpty && tree.frameOfOutlineCell(atRow: 3).isEmpty)
    checkFolderKeys(tree, window: window)
    folderDisclosure(tree, row: 0).performClick(nil)
    precondition(tree.numberOfRows == 2)
    view.shortcutDocument = doc
    selectionChanges = 0
    view.reload(entries, currentID: doc.id, selectID: nil)
    precondition(tree.numberOfRows == 2 && action == nil)
    precondition(selectionChanges == 0 && view.selection == doc && tree.selectedRow == -1)
    precondition(view.selection?.parent == inner.id)
    tree.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    precondition(selectionChanges == 1 && view.shortcutDocument == nil && view.selection == folder)
    precondition(view.contextMenu(row: 0).item(withTitle: "새 폴더…") != nil)
    view.shortcutDocument = doc
    view.selectRoot()
    precondition(selectionChanges == 2 && view.selection == nil)
    precondition(view.contextMenu(row: -1).item(withTitle: "새 문서…") != nil)
    folderDisclosure(tree, row: 0).performClick(nil)
    precondition(tree.numberOfRows == entries.count && action == nil)
    tree.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
    let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                 windowNumber: window.windowNumber, context: nil, characters: "\r",
                                 charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
    tree.keyDown(with: enter)
    precondition(action == .open && target == doc)
    view.activate(row: 2, by: .doubleClick)
    precondition(action == .keepOpen && target == doc)
    view.activate(row: 2)
    precondition(action == .open && target == doc)
    action = nil
    view.activate(row: 1, by: .doubleClick)
    view.activate(row: 3)
    precondition(action == nil && tree.numberOfRows == entries.count)
    view.activate(row: 3, by: .doubleClick)
    precondition(action == .open && target == file)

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
        _ = folderDisclosure(tree, row: 15)
        let horizontalOffset = scroll.documentVisibleRect.minX
        view.reload(nested, currentID: nil, selectID: nil)
        precondition(horizontalOffset > 0 && scroll.documentVisibleRect.minX == horizontalOffset)
        tree.scroll(.zero)
        _ = folderDisclosure(tree, row: 0)
        tree.scroll(NSPoint(x: horizontalOffset, y: 0))
        _ = folderDisclosure(tree, row: 15)
        tree.collapseItem(tree.item(atRow: 0))
        view.layoutSubtreeIfNeeded()
        precondition(scroll.documentVisibleRect.minX == 0 && tree.numberOfRows == 1)
    }
    let documents = (0..<90).map { WorkspaceEntry(id: "doc\($0)", parent: nil, name: "안건 \($0)", kind: .document) }
    view.reload(entries + documents, currentID: documents.last?.id, selectID: documents.last!.id)
    view.layoutSubtreeIfNeeded()
    let origin = scroll.documentVisibleRect.origin
    view.shortcutDocument = doc
    selectionChanges = 0
    view.reload(entries + documents, currentID: doc.id, selectID: nil)
    precondition(origin.y > 0 && scroll.documentVisibleRect.origin == origin)
    precondition(tree.numberOfRows == 92 && selectionChanges == 0)
    view.reload(entries + documents, currentID: doc.id, selectID: doc.id)
    precondition(view.shortcutDocument == nil && view.selection == doc && selectionChanges == 0)
    precondition(tree.numberOfRows == 94 && scroll.documentVisibleRect.intersects(tree.rect(ofRow: 2)))
    print("워크스페이스 탐색기 선택·접기·스크롤, 즐겨찾기·우클릭 메뉴, 폴더 드롭 통과")
}

@MainActor
func checkExplorerMenuTargets() {
    let home = AccountOrganization(id: "home", name: "개인", role: "admin")
    let guest = AccountOrganization(id: "guest", name: "팀", role: "guest")
    let profile = AccountProfile(userID: "u", email: "u@example.invalid", personalOrganizationID: home.id,
                                 organizations: [home, guest])
    let own = WorkspaceChoice(id: "a", name: "자료", organizationID: home.id, remote: nil, copy: nil, isDefault: true)
    var remote = AccountWorkspace(id: "b", organizationID: guest.id, name: "자료", published: true,
                                  canMigrateLocalV2: false, role: .editor)
    let view = WorkspaceSidebar(name: own.name)
    func configure() {
        let shared = WorkspaceChoice(id: remote.id, name: remote.name, organizationID: guest.id, remote: remote,
                                     copy: nil, isDefault: false)
        view.configure(profile: profile, choices: [own, shared], currentID: own.id, offline: false)
    }
    configure()
    view.revealOrganization(guest.id)
    let tree = view.tree
    guard let space = visibleExplorerSpace(tree, id: remote.id) else { preconditionFailure() }
    tree.expandItem(space)
    let doc = WorkspaceEntry(id: "d", parent: nil, name: "문서", kind: .document)
    let file = WorkspaceEntry(id: "f", parent: nil, name: "파일", kind: .file)
    view.setPreview([doc, file], for: remote.id)
    func menu(_ item: Any) -> NSMenu { view.contextMenu(row: tree.row(forItem: item)) }
    let create = menu(space)
    var routed = false
    view.onSpaceAction = { choice, action, entry, _ in
        precondition(choice.id == remote.id && action == .newDocument && entry == nil)
        routed = true
    }
    let index = create.indexOfItem(withTitle: "새 문서…")
    precondition(index >= 0)
    create.performActionForItem(at: index)
    precondition(routed && view.activeSpaceID == own.id)
    precondition(menu(space.items[file.id]!).item(withTitle: "현재 문서에 첨부") == nil)
    routed = false
    remote.role = .viewer
    configure()
    create.performActionForItem(at: index)
    precondition(!routed && menu(space).items.isEmpty)
    precondition(menu(space.items[doc.id]!).items.map(\.title) == ["열기", "즐겨찾기에 추가"])
    remote.role = .editor
    remote.documentID = doc.id
    configure()
    precondition(menu(space.items[doc.id]!).item(withTitle: "이름 변경…") == nil)
    print("다른 조직의 워크스페이스 우클릭 대상과 권한 변경 후 작업 차단 통과")
}

@MainActor
private func folderDisclosure(_ tree: NSOutlineView, row: Int) -> NSButton {
    let rowView = tree.rowView(atRow: row, makeIfNecessary: true)!
    let key = NSOutlineView.disclosureButtonIdentifier
    guard let button = rowView.subviews.first(where: { $0.identifier == key }) as? NSButton,
          let cell = rowView.view(atColumn: 0) as? SidebarCell else { preconditionFailure("폴더 펼침 버튼 누락") }
    let frame = button.convert(button.bounds, to: tree)
    precondition(frame == tree.frameOfOutlineCell(atRow: row))
    precondition(abs(frame.midX - 13 - 10 * CGFloat(tree.level(forRow: row))) <= 0.5)
    precondition(cell.convert(cell.bounds, to: tree).minX >= frame.maxX)
    let point = tree.convert(NSPoint(x: frame.midX, y: frame.midY), to: tree.superview)
    precondition(tree.hitTest(point) === button)
    return button
}

@MainActor
private func checkFolderKeys(_ tree: NSOutlineView, window: NSWindow) {
    window.makeFirstResponder(tree)
    tree.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
    for (key, symbol, count) in [(123, "\u{F702}", 3), (124, "\u{F703}", 4)] {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                                     timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                     characters: symbol, charactersIgnoringModifiers: symbol,
                                     isARepeat: false, keyCode: UInt16(key))!
        tree.keyDown(with: event)
        precondition(tree.numberOfRows == count)
    }
}

@MainActor
private func checkSidebarDrops(_ view: WorkspaceSidebar, tree: NSOutlineView, folder: WorkspaceEntry,
                               inner: WorkspaceEntry, doc: WorkspaceEntry, file: WorkspaceEntry) {
    let validate = #selector(NSOutlineViewDataSource.outlineView(_:validateDrop:proposedItem:proposedChildIndex:))
    precondition(view.responds(to: validate))
    let info = SidebarDrag()
    info.draggingSource = tree
    info.draggingDestinationWindow = tree.window
    defer { info.draggingPasteboard.releaseGlobally() }
    var moves: [(WorkspaceEntry, String?)] = []
    view.onMove = { moves.append(($0, $1)) }
    defer { view.onMove = nil }
    func drag(_ row: Int) {
        let writer = view.outlineView(tree, pasteboardWriterForItem: tree.item(atRow: row)!)!
        info.draggingPasteboard.clearContents()
        precondition(info.draggingPasteboard.writeObjects([writer]))
        precondition(info.draggingPasteboard.availableType(from: tree.registeredDraggedTypes) != nil)
    }
    func hover(_ row: Int) -> NSDragOperation {
        let rect = tree.rect(ofRow: row)
        info.draggingLocation = tree.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        return view.outlineView(tree, validateDrop: info, proposedItem: nil, proposedChildIndex: row)
    }
    func drop(_ row: Int) -> Bool {
        view.outlineView(tree, acceptDrop: info, item: tree.item(atRow: row), childIndex: NSOutlineViewDropOnItemIndex)
    }
    drag(0)
    precondition(!view.acceptsRootDrop(info) && !view.dropAtRoot(info))
    precondition(hover(0).isEmpty && !drop(0))
    precondition(hover(1).isEmpty && !drop(1))
    drag(2)
    precondition(hover(1).isEmpty && !drop(1))
    precondition(hover(3).isEmpty && !drop(3))
    precondition(!view.outlineView(tree, acceptDrop: info, item: tree.item(atRow: 0), childIndex: 0))
    info.draggingSource = NSOutlineView()
    precondition(!view.acceptsRootDrop(info) && !view.dropAtRoot(info) && !drop(0))
    info.draggingSource = tree
    precondition(moves.isEmpty)
    precondition(hover(0) == .move && drop(0))
    precondition(moves.count == 1 && moves[0] == (doc, folder.id))
    drag(3)
    precondition(hover(1) == .move && drop(1))
    precondition(moves.count == 2 && moves[1] == (file, inner.id))
    drag(1)
    let blank = NSPoint(x: tree.visibleRect.midX, y: tree.visibleRect.midY)
    precondition(tree.row(at: blank) == -1)
    info.draggingLocation = tree.convert(blank, to: nil)
    precondition(view.outlineView(tree, validateDrop: info, proposedItem: nil, proposedChildIndex: 2) == .move)
    precondition(view.acceptsRootDrop(info) && view.dropAtRoot(info))
    precondition(moves.count == 3 && moves[2] == (inner, nil))
    let conflict = WorkspaceEntry(id: "conflict", parent: nil, name: inner.name, kind: .document)
    view.reload([folder, inner, doc, file, conflict], currentID: doc.id, selectID: nil)
    precondition(!view.acceptsRootDrop(info) && !view.dropAtRoot(info) && moves.count == 3)
    view.reload([folder, inner, doc, file], currentID: doc.id, selectID: nil)
}

@MainActor
final class SidebarDrag: NSObject, NSDraggingInfo {
    var draggingSource: Any?
    var draggingDestinationWindow: NSWindow?
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingLocation = NSPoint.zero
    var draggingSourceOperationMask = NSDragOperation.move
    let draggedImageLocation = NSPoint.zero
    nonisolated var draggedImage: NSImage? { nil }
    let draggingSequenceNumber = 1
    var draggingFormation = NSDraggingFormation.none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight = NSSpringLoadingHighlight.none
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
