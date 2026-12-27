import AppKit

@MainActor
func checkPaneViews() throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory, create: true)
    defer { clearNavigationHistory(store) }
    let title = "회의록 · 결정 사항과 후속 작업을 함께 정리하는 아주 긴 제목"
    let doc = try store.create(.document, name: title, parent: nil)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    let window = owner.window!
    defer { window.close() }
    window.setContentSize(CGSize(width: 1_140, height: 680))
    window.contentView?.layoutSubtreeIfNeeded()
    let host = owner.paneView
    let a = owner.paneLayout.activePane!
    let first = owner.paneScroll(a)!
    let original = host.tiles[a]!
    precondition(first.superview === original && original.header.isHidden)
    precondition(first.frame == original.bounds && first.frame.width > 525)
    precondition(host.tabs.values.first?.toolTip == title)
    let strip = host.tabBar
    let tab = owner.paneLayout.activeTab!.id
    precondition(window.styleMask.contains(.fullSizeContentView) && window.titleVisibility == .hidden)
    precondition(strip.frame.maxY == window.contentView!.bounds.maxY && strip.frame.height == 40)
    precondition(strip.convert(strip.bounds, to: nil).minY == first.convert(first.bounds, to: nil).maxY)
    precondition(owner.detail.status.convert(owner.detail.status.bounds, to: nil).maxY <= 22)
    precondition(owner.detail.status.window === window && owner.syncUI.button.window === window)
    let syncFrame = owner.syncUI.button.convert(owner.syncUI.button.bounds, to: nil)
    precondition(syncFrame.maxX >= window.frame.width - 12 && syncFrame.maxY <= 22)
    precondition(owner.detail.status.image != nil && owner.detail.status.imagePosition == .imageOnly)
    window.subtitle = "편집 알림"
    precondition(owner.detail.notice.stringValue == window.subtitle)
    window.subtitle = ""
    precondition(owner.detail.notice.stringValue.isEmpty)
    try owner.openPaneTab(doc.id)
    let other = owner.paneLayout.activePane!
    precondition(other != a && host.tiles[other]!.header.isHidden)
    precondition(owner.paneScroll(other)!.frame == host.paneBounds)
    precondition(host.moreMenu().item(withTitle: "다른 탭으로 이동")?.submenu?.numberOfItems == 1)
    owner.performPaneAction(.selectTab(tab))
    precondition(original.header.isHidden && first.frame == host.paneBounds)
    let more = host.moreMenu()
    precondition(more.item(withTitle: "바로가기에 추가")?.target === owner)
    precondition(more.item(withTitle: "파일 첨부…")?.action == #selector(owner.attachFile(_:)))
    precondition(host.tabMenu().items.filter { !$0.isSeparatorItem }.count == 2)

    let menu = NSMenu()
    menu.installPaneCommands()
    precondition(menu.item(withTitle: "오른쪽으로 분할")?.keyEquivalent == "d")
    precondition(menu.item(withTitle: "아래로 분할")?.keyEquivalent == "")
    let split = more.indexOfItem(withTitle: "오른쪽으로 분할")
    precondition(split >= 0)
    more.performActionForItem(at: split)
    let b = owner.paneLayout.activePane!
    precondition(a != b && !original.header.isHidden && first.superview === original)
    precondition(window.firstResponder === owner.editor && host.tiles[b]?.isHidden == false)
    let line = host.subviews.compactMap { $0 as? PaneDividerView }.first!
    let before = original.frame.width
    precondition(line.accessibilityPerformIncrement() && original.frame.width > before)
    let rect = original.frame
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let header = host.tiles[b]!.header
    func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: host.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    let start = host.convert(header.bounds, from: header).origin
    let state = owner.paneLayout
    header.mouseDown(with: event(.leftMouseDown, start))
    header.mouseDragged(with: event(.leftMouseDragged, center))
    precondition(host.preview.drop?.frames.count == 2)
    header.mouseUp(with: event(.leftMouseUp, CGPoint(x: -1, y: -strip.bounds.height - 1)))
    precondition(owner.paneLayout == state && host.preview.isHidden && first.superview === original)
    header.mouseDown(with: event(.leftMouseDown, start))
    header.mouseDragged(with: event(.leftMouseDragged, center))
    header.mouseUp(with: event(.leftMouseUp, center))
    precondition(original.frame.minX > 0)
    precondition(first.superview === original && window.firstResponder === owner.editor)
    let right = original.frame
    for (point, direction) in [(CGPoint(x: right.midX, y: right.minY + 1), PaneDirection.up),
                               (CGPoint(x: right.midX, y: right.maxY - 1), .down),
                               (CGPoint(x: right.minX + 1, y: right.midY), .left),
                               (CGPoint(x: right.maxX - 1, y: right.midY), .right)] {
        precondition(PaneDrop.direction(at: point, in: right) == direction)
    }
    let sidebar = owner.sidebar
    sidebar.canOrganize = false
    let writer = sidebar.outlineView(sidebar.tree, pasteboardWriterForItem: sidebar.active.items[doc.id]!)
    precondition(writer != nil, "보기 권한으로도 문서를 나란히 열 수 있어야 합니다.")
    let drag = SidebarDrag()
    defer { drag.draggingPasteboard.releaseGlobally() }
    drag.draggingDestinationWindow = window
    let destination = first.documentView as! OutlineEditor
    destination.updateDragTypeRegistration()
    precondition(destination.registeredDraggedTypes.contains(WorkspaceSidebar.dragType))
    drag.draggingPasteboard.clearContents()
    precondition(drag.draggingPasteboard.writeObjects([writer!]))
    drag.draggingSource = sidebar.tree
    drag.draggingLocation = host.convert(CGPoint(x: right.midX, y: right.maxY - 1), to: nil)
    precondition(destination.draggingEntered(drag) == .move)
    let proposed = host.preview.drop!.frames[0]
    precondition(destination.prepareForDragOperation(drag) && destination.performDragOperation(drag))
    let c = owner.paneLayout.activePane!
    precondition(host.tiles[c]?.frame == proposed && c != b && c != a)
    precondition(!owner.current!.dirty && first.superview === original)
    owner.performPaneAction(.toggleFloat(c))
    precondition(owner.paneLayout.activeTab?.floating[c] != nil)
    owner.performPaneAction(.minimize(c))
    precondition(host.tiles[c]?.isHidden == true)
    owner.activatePane(c)
    precondition(host.tiles[c]?.isHidden == false)
    owner.performPaneAction(.toggleFloat(c))
    precondition(host.tiles[c]?.frame == proposed)
    owner.performPaneAction(.zoom(c))
    precondition(original.isHidden && host.tiles[c]?.frame == host.paneBounds)
    owner.performPaneAction(.zoom(c))
    precondition(!original.isHidden && first.superview === original)
    window.closePaneOrWindow(nil)
    precondition(host.tiles[c] == nil && !owner.paneLayout.panes.contains(c))
}
