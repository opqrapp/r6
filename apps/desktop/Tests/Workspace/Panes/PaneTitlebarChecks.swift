import AppKit

@MainActor
func checkExplorerPosition(_ owner: WorkspaceWindow, tab: UUID) {
    let root = owner.window!.contentView!
    let strip = owner.paneView.tabBar
    let tabFrame = strip.tabs[tab]!.frame
    let dropBounds = strip.dropBounds
    precondition(dropBounds.contains(tabFrame) && tabFrame.minX == 4)
    let toolbar = owner.paneView.toolbar
    precondition(strip.superview === toolbar && strip.frame.minX == toolbar.tabArea.minX)
    precondition(toolbar.subviews.compactMap { $0 as? NSTextField }.isEmpty)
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
        let extent = toolbar.convert(area, from: root)
        precondition(strip.frame.maxX == min(extent.maxX, toolbar.tabArea.maxX))
        precondition(strip.tabs[tab]!.frame == tabFrame)
        precondition((strip.dropBounds.width > dropBounds.width) == collapsed)
    }
}

@MainActor
func checkTitlebarResizing() throws {
    let url = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let store = try WorkspaceStore(url: url, create: true)
    defer { clearNavigationHistory(store) }
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: "회의 준비")])
    let document = try store.create(.document, name: "창 크기 검사", parent: nil, rows: [row])
    let comments = WorkspaceComments()
    comments.open(store)
    let segment = CommentSegment(rowID: row.id, start: 0, quote: "회의 준비", prefix: "", suffix: "")
    _ = try comments.add(documentID: document.id, anchor: CommentAnchor(segments: [segment]), body: "일정 확인")
    let owner = WorkspaceWindow(store: store)
    defer { owner.close() }
    try owner.start()
    let window = owner.window!
    let root = window.contentView!
    let host = owner.paneView
    let toolbar = host.toolbar
    let first = owner.paneLayout.activePane!
    owner.sidebarItem!.isCollapsed = true
    // With sharing visible, a minimum-width split cannot keep its tabs in the title bar.
    owner.detail.presence.share.isHidden = false
    window.setContentSize(CGSize(width: 1000, height: 520))
    root.layoutSubtreeIfNeeded()
    owner.performPaneAction(.split(first, .right))
    let left = host.tiles[first]!
    let right = host.tiles[owner.paneLayout.activePane!]!
    let bar = right.tabBar
    let editor = owner.editor!
    let tab = bar.tabs.values.first!
    func checkMerged() {
        root.layoutSubtreeIfNeeded()
        precondition(left.tabBar.superview === toolbar && bar.superview === toolbar)
        precondition(left.header.frame.minY == 0 && right.header.frame.minY == 0)
        precondition(left.tabBar.frame.maxX == toolbar.convert(left.bounds, from: left).maxX)
        precondition(bar.frame.minX == toolbar.convert(right.bounds, from: right).minX)
        precondition(bar.frame.maxX == toolbar.tabArea.maxX && bar.frame.height == 40)
        precondition(toolbar.tabArea.contains(left.tabBar.frame))
        precondition(!tab.isHiddenOrHasHiddenAncestor && tab.frame.width >= 85)
        precondition(owner.editor === editor && window.firstResponder === editor)
    }
    checkMerged()
    let cut = owner.paneLayout.geometry(in: host.bounds).dividers.first!
    precondition(host.resize(cut, at: CGPoint(x: host.bounds.maxX, y: 0)))
    root.layoutSubtreeIfNeeded()
    for tile in [left, right] {
        precondition(tile.tabBar.superview === tile && tile.header.frame.minY == 34)
        precondition(tile.tabBar.bounds.width == tile.bounds.width)
    }
    precondition(window.firstResponder === editor)
    owner.performPaneAction(.balance)
    checkMerged()
    owner.performPaneAction(.zoom(first))
    root.layoutSubtreeIfNeeded()
    precondition(bar.isHiddenOrHasHiddenAncestor && left.tabBar.frame == toolbar.tabArea)
    owner.performPaneAction(.zoom(first))
    owner.activatePane(right.header.id)
    checkMerged()

    window.setContentSize(CGSize(width: 1000, height: window.contentMinSize.height))
    owner.activatePane(first)
    root.layoutSubtreeIfNeeded()
    checkDocumentButtons(in: right, visibleCount: 1)
    right.commentButton.performClick(nil)
    checkOpenCommentLayout(in: right)
    precondition(owner.editor === editor && bar.superview === toolbar && !editor.isHiddenOrHasHiddenAncestor)
    checkDocumentButtons(in: left, visibleCount: 1)

    // The last point of available editor width decides whether the header stays visible.
    for width: CGFloat in [441, 440, 441] {
        let x = host.bounds.maxX - width - cut.frame.width / 2
        precondition(host.resize(cut, at: CGPoint(x: x, y: 0)))
        checkOpenCommentLayout(in: right)
        precondition(right.bounds.width == width && bar.superview === toolbar)
        precondition(right.commentHost.bounds.width == (width == 441 ? 180 : width))
    }
    precondition(host.resize(cut, at: CGPoint(x: host.bounds.maxX, y: 0)))
    checkOpenCommentLayout(in: right)
    precondition(editor.isHiddenOrHasHiddenAncestor && bar.superview === right)
    owner.commentUI.panel.close.performClick(nil)
    root.layoutSubtreeIfNeeded()
    precondition(right.commentHost.isHidden && !editor.isHiddenOrHasHiddenAncestor)
    checkDocumentButtons(in: right, visibleCount: 1)
    owner.performPaneAction(.close(first))
    root.layoutSubtreeIfNeeded()
    precondition(left.tabBar.superview == nil && bar.frame == toolbar.tabArea)
}

@MainActor
func checkDocumentButtons(in tile: PaneTile, visibleCount: Int?) {
    let root = tile.window!.contentView!
    root.layoutSubtreeIfNeeded()
    let header = tile.header.frame
    func frame(_ button: NSButton) -> CGRect {
        let box = tile.convert(button.bounds, from: button)
        precondition(!button.isHiddenOrHasHiddenAncestor && button.image != nil && header.contains(box))
        let point = tile.convert(CGPoint(x: box.midX, y: box.midY), to: root.superview)
        precondition(root.hitTest(point) === button)
        return box
    }
    let star = frame(tile.star)
    let completed = frame(tile.completedRows.toggle)
    let path = tile.header.breadcrumb!
    precondition(tile.convert(path.bounds, from: path).maxX <= star.minX && star.maxX <= completed.minX)
    let comments = tile.commentButton
    if let visibleCount {
        let bubble = frame(comments)
        precondition(tile.commentHost.isHidden && comments.title == (visibleCount == 0 ? "" : String(visibleCount)))
        precondition(completed.maxX <= bubble.minX && bubble.maxX >= header.maxX - 16)
        precondition(comments.accessibilityLabel()?.contains("토의") == true)
    } else {
        precondition(comments.isHidden && completed.maxX >= header.maxX - 16)
    }
}

@MainActor
func checkOpenCommentLayout(in tile: PaneTile) {
    tile.window!.contentView!.layoutSubtreeIfNeeded()
    let scroll = tile.subviews.compactMap { $0 as? NSScrollView }.first!
    let tabs = tile.convert(tile.tabBar.bounds, from: tile.tabBar)
    let comments = tile.commentHost.frame
    precondition(!tile.commentHost.isHiddenOrHasHiddenAncestor && tile.commentButton.isHidden)
    precondition(comments.minY == tabs.maxY && comments.maxY == tile.bounds.maxY)
    precondition(comments.maxX == tile.bounds.maxX)
    if tile.bounds.width < 441 {
        precondition(comments.width == tile.bounds.width && tile.header.isHidden && scroll.isHidden)
        precondition(tile.star.isHiddenOrHasHiddenAncestor)
        return
    }
    let header = tile.header.frame
    precondition(!tile.header.isHidden && !scroll.isHidden)
    precondition(header.minY == comments.minY && header.maxY == scroll.frame.minY)
    precondition(header.maxX == scroll.frame.maxX && header.maxX + 1 == comments.minX)
    precondition(scroll.frame.width >= 260 && scroll.frame.maxY == comments.maxY)
    precondition(comments.width >= 180 && comments.width <= CommentPanel.width)
    checkDocumentButtons(in: tile, visibleCount: nil)
}
