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
    let first = owner.paneScroll(owner.paneLayout.activeTab!.id)!
    let original = host.tiles[a]!
    precondition(first.superview === original && first.frame.width > 525)
    checkPaneButtons(in: original, single: true)
    let editor = owner.editor!
    editor.allowsMotion = false
    editor.focus(on: 0)
    editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
    let handle = original.convert(editor.visibleRows().first!.handle, from: editor)
    precondition(handle.minY >= original.header.frame.maxY)
    let root = original.header.breadcrumb!.root
    precondition(!root.isHiddenOrHasHiddenAncestor && editor.focusID != nil)
    root.performClick(nil)
    precondition(root.isHidden && editor.focusID == nil)
    precondition(host.tabs.values.first?.toolTip == title + " · 임시 탭")
    let strip = host.toolbar
    let tab = owner.paneLayout.activeTab!.id
    checkExplorerPosition(owner, tab: tab)
    precondition(window.styleMask.contains(.fullSizeContentView) && window.titleVisibility == .hidden)
    precondition(strip.frame.maxY == window.contentView!.bounds.maxY && strip.frame.height == 40)
    precondition(strip.convert(strip.bounds, to: nil).minY == original.convert(original.bounds, to: nil).maxY)
    let grip = strip.convert(CGPoint(x: 98, y: strip.bounds.midY), to: strip.superview)
    precondition(strip.hitTest(grip) === strip)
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
    let next = try store.create(.document, name: "자료", parent: nil)
    let third = try store.create(.document, name: "일정", parent: nil)
    try owner.refresh()
    try owner.openPaneTab(doc.id)
    precondition(owner.paneLayout.tabIDs == [tab] && owner.editor === editor)
    let buttons = original.tabBar.subviews.compactMap { $0 as? PaneButton }
    buttons.first { $0.toolTip == "아래로 분할" }!.performClick(nil)
    let upper = original
    let lower = host.tiles[owner.paneLayout.activePane!]!
    precondition(owner.currentID == doc.id && owner.editor !== editor)
    precondition(owner.paneLayout.group(a)?.active == tab && owner.paneLayout.tabs.count == 2)
    precondition(upper.frame.maxY <= lower.frame.minY)
    precondition(window.firstResponder === owner.editor && !original.isHidden)
    precondition(host.moreMenu().item(withTitle: "탭을 다른 패널로 이동")?.submenu?.numberOfItems == 1)
    precondition(upper.tabBar.tabs.keys.first == tab && lower.tabBar.tabs[tab] == nil)
    checkPaneButtons(in: upper)
    checkPaneButtons(in: lower)
    precondition(upper.header.title.font == lower.header.title.font)
    precondition(upper.header.title.textColor == lower.header.title.textColor)
    host.runMenuAction(host.moveMenu(a).item(withTitle: "확대")!)
    precondition(owner.paneLayout.activePane == a && lower.isHidden)
    checkPaneButtons(in: upper)
    host.runMenuAction(host.moveMenu(a).item(withTitle: "확대 해제")!)
    precondition(!lower.isHidden && !upper.isHidden)
    checkPaneButtons(in: lower).performClick(nil)
    precondition(window.firstResponder === editor && owner.editor === editor)
    precondition(owner.paneLayout.activePane == a && upper.frame == host.paneBounds)
    checkPaneButtons(in: upper, single: true)

    owner.performPaneAction(.selectTab(tab))
    precondition(original.frame == host.paneBounds)
    try owner.openInPane(next.id, at: a, direction: .right)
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
    precondition(host.tabMenu().items.filter { !$0.isSeparatorItem }.count == 1)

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
    guard case .split(a, .right) = more.items[split].representedObject as? PaneAction else {
        preconditionFailure("더 보기의 분할 메뉴가 활성 패널을 가리키지 않습니다.")
    }
    try owner.openInPane(next.id, at: a, direction: .right)
    let b = owner.paneLayout.activePane!
    precondition(a != b && !original.header.isHidden && first.superview === original)
    precondition(window.firstResponder === owner.editor && host.tiles[b]?.isHidden == false)
    let rightTile = host.tiles[b]!
    let existing = owner.editor
    try owner.openPaneTab(third.id)
    let thirdTab = owner.paneLayout.activeTab!.id
    precondition(rightTile.tabBar.tabs.count == 2 && original.tabBar.tabs.count == 1)
    precondition(original.tabBar.tabs[tab]?.isAccessibilitySelected() == true)
    checkTabBarButtons(rightTile.tabBar)
    let normalSize = rightTile.tabBar.frame.size
    rightTile.tabBar.setFrameSize(CGSize(width: PaneLayout.minimumSize.width, height: normalSize.height))
    rightTile.tabBar.positionTabs()
    checkTabBarButtons(rightTile.tabBar)
    let narrowTabs = rightTile.tabBar.tabs.values.sorted { $0.frame.minX < $1.frame.minX }
    precondition(narrowTabs.allSatisfy { !$0.isHidden && $0.frame.width >= 85 })
    precondition(narrowTabs[0].frame.maxX <= narrowTabs[1].frame.minX)
    rightTile.tabBar.setFrameSize(normalSize)
    rightTile.tabBar.positionTabs()
    owner.performPaneAction(.nextTab(true))
    precondition(owner.editor === existing && owner.paneLayout.activePane == b)
    precondition(editor.window === window && first.superview === original)
    precondition(rightTile.header.title.stringValue.isEmpty && rightTile.header.toolTip == next.name)
    owner.performPaneAction(.closeTab(thirdTab))
    precondition(owner.editor === existing && owner.paneLayout.groups.count == 2)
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
    let writer = sidebar.outlineView(sidebar.tree, pasteboardWriterForItem: sidebar.active.items[third.id]!)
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
    precondition(host.tiles[c] == nil && owner.paneLayout.group(c) == nil)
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
    let editor = owner.paneScroll(owner.paneLayout.group(a)!.active)!
    let neighbor = owner.paneScroll(owner.paneLayout.group(b)!.active)!
    let original = editor.frame
    precondition(first.commentButton.title == "댓글 0" && !second.commentButton.isHidden)
    second.commentButton.performClick(nil)
    root.layoutSubtreeIfNeeded()
    precondition(owner.paneLayout.activePane == b && first.commentHost.isHidden)
    precondition(editor.frame == original && !second.commentHost.isHidden)
    precondition(second.commentHost.bounds.width == second.bounds.width)
    precondition(neighbor.frame.maxY < second.commentHost.frame.minY)

    // Each visible document can show its own comments.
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
    precondition(dropBounds.contains(tabFrame) && tabFrame.minX == 4)
    precondition(strip.superview === owner.paneView.tiles[owner.paneLayout.activePane!])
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
        precondition(strip.dropBounds.width == area.width && strip.tabs[tab]!.frame == tabFrame)
        precondition((strip.dropBounds.width > dropBounds.width) == collapsed)
    }
}

@MainActor
@discardableResult
private func checkPaneButtons(in tile: PaneTile, single: Bool = false) -> PaneButton {
    let root = tile.window!.contentView!
    root.layoutSubtreeIfNeeded()
    let (strip, rest) = tile.bounds.divided(atDistance: 34, from: .minYEdge)
    let (top, body) = rest.divided(atDistance: 28, from: .minYEdge)
    precondition(tile.tabBar.frame == strip && tile.tabBar.tabs.count == 1)
    let scroll = tile.subviews.compactMap { $0 as? NSScrollView }.first!
    let (footer, editor) = body.divided(atDistance: 26, from: .maxYEdge)
    precondition(tile.header.frame == top && scroll.frame == editor && scroll.scrollerInsets.top == 0)
    let comments = tile.commentButton
    precondition(!comments.isHidden && tile.commentHost.isHidden && comments.image != nil)
    precondition(footer.contains(comments.frame) && comments.frame.maxX > footer.maxX - 10)
    let point = tile.convert(CGPoint(x: comments.frame.midX, y: comments.frame.midY), to: root.superview)
    precondition(root.hitTest(point) === comments)
    checkTabBarButtons(tile.tabBar)
    precondition(!tile.header.subviews.contains { $0 is NSButton })
    precondition(tile.header.breadcrumb?.root.isHidden == true)
    precondition(tile.header.singlePane == single && tile.header.breadcrumb?.isHidden == false)
    let tab = tile.tabBar.tabs.values.first!
    let buttons = tab.subviews.compactMap { $0 as? PaneButton }
    precondition(buttons.count == 1)
    let close = buttons[0]
    precondition(close.toolTip == "탭 닫기" && close.accessibilityLabel() == "탭 닫기")
    precondition(close.image != nil && !close.isHiddenOrHasHiddenAncestor && tab.bounds.contains(close.frame))
    let center = tab.convert(CGPoint(x: close.frame.midX, y: close.frame.midY), to: root.superview)
    precondition(root.hitTest(center) === close)
    return close
}

@MainActor
private func checkTabBarButtons(_ bar: WorkspaceTabBar) {
    let root = bar.window!.contentView!
    let buttons = bar.subviews.compactMap { $0 as? PaneButton }
    precondition(buttons.count == 2)
    func frame(_ label: String) -> CGRect {
        guard let button = buttons.first(where: { $0.toolTip == label }) else {
            preconditionFailure("탭 줄에 ‘\(label)’ 버튼이 없습니다.")
        }
        let box = button.frame
        precondition(!button.isHiddenOrHasHiddenAncestor && button.image != nil && button.accessibilityLabel() == label)
        precondition(bar.bounds.contains(box) && box.width == 26 && box.midY == bar.bounds.midY)
        let center = bar.convert(CGPoint(x: box.midX, y: box.midY), to: root.superview)
        precondition(root.hitTest(center) === button)
        return box
    }
    let right = frame("오른쪽으로 분할")
    let down = frame("아래로 분할")
    let visible = bar.tabs.values.filter { !$0.isHidden }
    guard let end = visible.map({ $0.frame.maxX }).max() else { preconditionFailure("표시된 탭이 없습니다.") }
    precondition(right.maxX == down.minX && down.maxX == bar.bounds.maxX - 4)
    precondition(right.minX >= end + 4 && bar.newTabAnchor.minX == end + 4)
}
