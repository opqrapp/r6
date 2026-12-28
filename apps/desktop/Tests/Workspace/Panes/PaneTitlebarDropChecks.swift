import AppKit

@MainActor
func checkTitlebarDrops() throws {
    let url = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let store = try WorkspaceStore(url: url, create: true)
    defer { clearNavigationHistory(store) }
    _ = try store.create(.document, name: "회의록", parent: nil)
    let owner = WorkspaceWindow(store: store)
    defer { owner.close() }
    try owner.start()
    let window = owner.window!
    window.setContentSize(CGSize(width: 1_220, height: 680))
    window.contentView?.layoutSubtreeIfNeeded()
    let host = owner.paneView
    let left = owner.paneLayout.activePane!
    owner.performPaneAction(.split(left, .right))
    let right = owner.paneLayout.activePane!
    let note = try store.create(.document, name: "참고 자료", parent: nil)
    try owner.refresh()
    window.contentView?.layoutSubtreeIfNeeded()

    let target = host.tiles[left]!
    let source = host.tiles[right]!
    let bar = target.tabBar
    precondition(bar.superview === host.toolbar && bar.registeredDraggedTypes.contains(WorkspaceSidebar.dragType))
    let location = bar.convert(CGPoint(x: 5, y: bar.bounds.midY), to: nil)
    precondition(!host.bounds.contains(host.convert(location, from: nil)))
    guard case .move(right, left, nil) = host.headerDrop(source.header, at: location)?.action else {
        preconditionFailure("제목 표시줄의 탭에 패널을 놓으면 두 위치를 교환해야 합니다.")
    }

    let sidebar = owner.sidebar
    let writer = sidebar.outlineView(sidebar.tree, pasteboardWriterForItem: sidebar.active.items[note.id]!)!
    let drag = SidebarDrag()
    defer { drag.draggingPasteboard.releaseGlobally() }
    drag.draggingDestinationWindow = window
    drag.draggingSource = sidebar.tree
    drag.draggingLocation = location
    drag.draggingPasteboard.clearContents()
    precondition(drag.draggingPasteboard.writeObjects([writer]))
    precondition(bar.draggingEntered(drag) == .move && host.preview.drop?.frames == [target.frame])
    bar.draggingExited(drag)
    precondition(host.preview.isHidden)
    let list = host.toolbar.list
    drag.draggingLocation = list.convert(CGPoint(x: list.bounds.midX, y: list.bounds.midY), to: nil)
    precondition(bar.draggingUpdated(drag).isEmpty && !bar.performDragOperation(drag))
    drag.draggingLocation = location
    precondition(bar.draggingEntered(drag) == .move && bar.performDragOperation(drag))
    precondition(host.preview.isHidden && owner.paneLayout.groups.count == 2)
    precondition(owner.paneLayout.activePane == left && owner.currentID == note.id)
    print("창 제목 표시줄에서 패널 위치 교환·탐색기 탭 열기와 드롭 취소 통과")
}
