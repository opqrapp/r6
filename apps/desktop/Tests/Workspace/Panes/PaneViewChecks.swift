import AppKit

@MainActor
func checkPaneViews() throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory, create: true)
    defer { clearNavigationHistory(store) }
    let title = "회의록 · 결정 사항과 후속 작업을 함께 정리하는 아주 긴 제목"
    let longRow = WorkspaceRow(depth: 0, content: [.init(type: .text, text: String(repeating: "한글abc", count: 26))])
    let doc = try store.create(.document, name: title, parent: nil, rows: [longRow])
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
    precondition(first.superview === original && first.frame.width > 525)
    checkPaneButtons(in: original, single: true)
    let editor = owner.editor!
    editor.allowsMotion = false
    editor.focus(on: 0)
    editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
    let back = original.convert(editor.visibleRows().first!.backButton!, from: editor)
    precondition(back.minY >= original.header.frame.maxY)
    editor.focusOutRow(nil)
    precondition(host.tabs.values.first?.toolTip == title + " · 임시 탭")
    let strip = host.tabBar
    let tab = owner.paneLayout.activeTab!.id
    checkExplorerPosition(owner, tab: tab)
    precondition(window.styleMask.contains(.fullSizeContentView) && window.titleVisibility == .hidden)
    precondition(strip.frame.maxY == window.contentView!.bounds.maxY && strip.frame.height == 40)
    precondition(strip.convert(strip.bounds, to: nil).minY == original.convert(original.bounds, to: nil).maxY)
    precondition(owner.detail.status.convert(owner.detail.status.bounds, to: nil).maxY <= 28)
    precondition(owner.detail.status.window === window && owner.syncUI.button.window === window)
    let syncFrame = owner.syncUI.button.convert(owner.syncUI.button.bounds, to: nil)
    let iconFrame = owner.rail.right.convert(owner.rail.right.bounds, to: nil)
    precondition(syncFrame.maxX <= iconFrame.minX && syncFrame.maxY <= iconFrame.maxY)
    precondition(iconFrame.maxX >= window.frame.width - 12)
    precondition(owner.detail.status.image != nil && owner.detail.status.imagePosition == .imageOnly)
    window.subtitle = "편집 알림"
    precondition(owner.detail.notice.stringValue == window.subtitle)
    window.subtitle = ""
    precondition(owner.detail.notice.stringValue.isEmpty)
    try owner.openPaneTab(doc.id)
    let other = owner.paneLayout.activePane!
    precondition(other != a && host.tiles[other]!.frame == host.paneBounds)
    precondition(host.moreMenu().item(withTitle: "다른 탭으로 이동")?.submenu?.numberOfItems == 1)
    let upper = host.tiles[other]!
    checkPaneButtons(in: upper, single: true).down.performClick(nil)
    let lower = host.tiles[owner.paneLayout.activePane!]!
    precondition(upper.frame.maxY <= lower.frame.minY)
    precondition(window.firstResponder === owner.editor && original.isHidden)
    let inactive = checkPaneButtons(in: upper)
    let selected = checkPaneButtons(in: lower)
    precondition(upper.header.title.font == lower.header.title.font)
    precondition(upper.header.title.textColor == lower.header.title.textColor)
    precondition(inactive.close.frame == selected.close.frame && inactive.zoom.frame == selected.zoom.frame)
    inactive.zoom.performClick(nil)
    precondition(owner.paneLayout.activePane == other && lower.isHidden)
    checkPaneButtons(in: upper, zoomed: true).zoom.performClick(nil)
    precondition(!lower.isHidden && !upper.isHidden)
    checkPaneButtons(in: lower).close.performClick(nil)
    precondition(owner.paneLayout.activePane == other && upper.frame == host.paneBounds)
    checkPaneButtons(in: upper, single: true)

    owner.performPaneAction(.selectTab(tab))
    precondition(original.frame == host.paneBounds)
    checkPaneButtons(in: original, single: true).right.performClick(nil)
    let beside = host.tiles[owner.paneLayout.activePane!]!
    precondition(original.frame.maxX <= beside.frame.minX && window.firstResponder === owner.editor)
    checkPaneButtons(in: original)
    checkPaneButtons(in: beside)
    window.closePaneOrWindow(nil)
    precondition(owner.paneLayout.activePane == a && original.frame == host.paneBounds)
    checkPaneButtons(in: original, single: true)
    let more = host.moreMenu()
    precondition(more.item(withTitle: "즐겨찾기에 추가")?.target === owner)
    precondition(more.item(withTitle: "파일 첨부…")?.action == #selector(owner.attachFile(_:)))
    precondition(host.tabMenu().items.filter { !$0.isSeparatorItem }.count == 2)

    let menu = NSMenu()
    menu.installPaneCommands()
    precondition(menu.item(withTitle: "새 탭…")?.keyEquivalent == "t")
    precondition(menu.item(withTitle: "오른쪽으로 분할")?.keyEquivalent == "d")
    precondition(menu.item(withTitle: "아래로 분할")?.keyEquivalent == "")
    for commands in [menu, host.moveMenu(a), more] {
        precondition(commands.items.allSatisfy { !$0.title.contains("띄우기") && !$0.title.contains("최소화") })
    }
    let split = more.indexOfItem(withTitle: "오른쪽으로 분할")
    precondition(split >= 0)
    more.performActionForItem(at: split)
    let b = owner.paneLayout.activePane!
    precondition(a != b && !original.header.title.isHidden && first.superview === original)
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
    owner.performPaneAction(.zoom(c))
    precondition(original.isHidden && host.tiles[c]?.frame == host.paneBounds)
    owner.performPaneAction(.zoom(c))
    precondition(!original.isHidden && first.superview === original)
    window.closePaneOrWindow(nil)
    precondition(host.tiles[c] == nil && !owner.paneLayout.panes.contains(c))
    checkPaneComments(owner, a, b)
    try checkDocumentCommentPanes()
}

@MainActor
private func checkPaneComments(_ owner: WorkspaceWindow, _ a: UUID, _ b: UUID) {
    let root = owner.window!.contentView!
    let host = owner.paneView
    owner.performPaneAction(.activate(a))
    let first = host.tiles[a]!
    let second = host.tiles[b]!
    let editor = owner.paneScroll(a)!
    let neighbor = owner.paneScroll(b)!
    let original = editor.frame
    precondition(first.commentButton.title == "댓글 0" && !second.commentButton.isHidden)
    second.commentButton.performClick(nil)
    root.layoutSubtreeIfNeeded()
    precondition(owner.paneLayout.activePane == b && first.commentHost.isHidden)
    precondition(editor.frame == original && !second.commentHost.isHidden)
    precondition(second.commentHost.bounds.width == second.bounds.width)
    precondition(neighbor.frame.maxY < second.commentHost.frame.minY)

    // Two views of the same document can independently show its comments.
    first.commentButton.performClick(nil)
    root.layoutSubtreeIfNeeded()
    precondition(owner.paneLayout.activePane == a && !second.commentHost.isHidden)
    precondition(!first.commentHost.isHidden && first.commentButton.isHidden)
    precondition(owner.commentUI.panel.superview === first.commentHost)
    precondition(editor.frame.maxY < first.commentHost.frame.minY)
    owner.performPaneAction(.zoom(a))
    root.layoutSubtreeIfNeeded()
    precondition(editor.frame.maxX < first.commentHost.frame.minX)
    precondition(first.commentHost.frame.maxX == first.bounds.maxX)
    precondition(first.commentHost.bounds.width >= 240)
    precondition(owner.commentUI.panel.frame == first.commentHost.bounds)
    owner.performPaneAction(.zoom(a))
    owner.toggleComments(nil)
    root.layoutSubtreeIfNeeded()
    precondition(editor.frame == original && first.commentHost.isHidden)
    precondition(!second.commentHost.isHiddenOrHasHiddenAncestor)
}

@MainActor
private func checkExplorerPosition(_ owner: WorkspaceWindow, tab: UUID) {
    let root = owner.window!.contentView!
    let strip = owner.paneView.tabBar
    let tabFrame = strip.tabs[tab]!.frame
    let dropBounds = strip.dropBounds
    precondition(tabFrame.minX == 88 && dropBounds.minX == tabFrame.minX,
                 "첫 탭과 드롭 영역은 창 제어 버튼 여백 바로 뒤에서 시작해야 합니다.")
    let rail = root.convert(owner.rail.right.bounds, from: owner.rail.right)
    let panel = root.convert(owner.panel.bounds, from: owner.panel)
    let detail = root.convert(owner.detail.bounds, from: owner.detail)
    precondition(detail.minX == root.bounds.minX && detail.maxX <= panel.minX)
    precondition(panel.width >= 180 && panel.maxX == root.bounds.maxX && rail.maxY <= panel.minY)
    for collapsed in [true, false] {
        owner.sidebarItem!.isCollapsed = collapsed
        root.layoutSubtreeIfNeeded()
        let area = root.convert(owner.detail.bounds, from: owner.detail)
        precondition(area.minX == detail.minX && (area.width > detail.width) == collapsed)
        precondition(root.convert(owner.rail.right.bounds, from: owner.rail.right) == rail)
        precondition(strip.dropBounds == dropBounds && strip.tabs[tab]!.frame == tabFrame)
    }
}

@MainActor
@discardableResult
private func checkPaneButtons(in tile: PaneTile, single: Bool = false, zoomed: Bool = false)
    -> (right: PaneButton, down: PaneButton, zoom: PaneButton, close: PaneButton) {
    let root = tile.window!.contentView!
    root.layoutSubtreeIfNeeded()
    let (top, body) = tile.bounds.divided(atDistance: 28, from: .minYEdge)
    let scroll = tile.subviews.compactMap { $0 as? NSScrollView }.first!
    let (footer, editor) = body.divided(atDistance: 26, from: .maxYEdge)
    precondition(tile.header.frame == top && scroll.frame == editor && scroll.scrollerInsets.top == 0)
    let comments = tile.commentButton
    precondition(!comments.isHidden && tile.commentHost.isHidden && comments.image != nil)
    precondition(footer.contains(comments.frame) && comments.frame.maxX > footer.maxX - 10)
    let point = tile.convert(CGPoint(x: comments.frame.midX, y: comments.frame.midY), to: root.superview)
    precondition(root.hitTest(point) === comments)
    let buttons = tile.header.subviews.compactMap { $0 as? PaneButton }
    precondition(buttons.count == 4 && !tile.header.title.isHiddenOrHasHiddenAncestor)
    precondition(tile.header.singlePane == single && tile.header.breadcrumb?.isHidden == false)
    func visible(_ name: String) -> PaneButton {
        let matches = buttons.filter { !$0.isHiddenOrHasHiddenAncestor && $0.toolTip == name }
        precondition(matches.count == 1, "\(name) 버튼은 패널마다 하나만 보여야 합니다.")
        let button = matches[0]
        precondition(button.image != nil && button.accessibilityLabel() == name)
        let box = button.convert(button.bounds, to: tile)
        precondition(!box.isEmpty && top.contains(box))
        let center = tile.convert(CGPoint(x: box.midX, y: box.midY), to: root.superview)
        precondition(root.hitTest(center) === button)
        return button
    }
    let right = visible("오른쪽으로 분할")
    let down = visible("아래로 분할")
    let zoom = visible(zoomed ? "확대 해제" : "확대")
    let close = visible("패널 닫기")
    precondition(zoom.isEnabled == !single)
    var edge = tile.header.bounds.maxX - 4
    for button in [close, zoom, down, right] {
        precondition(button.frame.width == 23 && button.frame.maxX == edge)
        precondition(button.frame.midY == tile.header.bounds.midY)
        edge = button.frame.minX
    }
    return (right, down, zoom, close)
}
