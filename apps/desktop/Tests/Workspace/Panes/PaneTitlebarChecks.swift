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
    _ = try store.create(.document, name: "창 크기 검사", parent: nil)
    let owner = WorkspaceWindow(store: store)
    defer { owner.close() }
    try owner.start()
    let window = owner.window!
    let root = window.contentView!
    let host = owner.paneView
    let toolbar = host.toolbar
    let first = owner.paneLayout.activePane!
    owner.sidebarItem!.isCollapsed = true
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

    // In a short pane the open thread covers the editor on both sides of the tab layout change.
    window.setContentSize(CGSize(width: 1000, height: window.contentMinSize.height))
    root.layoutSubtreeIfNeeded()
    right.commentButton.performClick(nil)
    root.layoutSubtreeIfNeeded()
    precondition(!right.commentHost.isHidden && editor.isHiddenOrHasHiddenAncestor && bar.superview === toolbar)
    precondition(host.resize(cut, at: CGPoint(x: host.bounds.maxX, y: 0)))
    root.layoutSubtreeIfNeeded()
    precondition(!right.commentHost.isHidden && editor.isHiddenOrHasHiddenAncestor && bar.superview === right)
    owner.toggleComments(nil)
    precondition(!editor.isHiddenOrHasHiddenAncestor)
    owner.performPaneAction(.close(first))
    root.layoutSubtreeIfNeeded()
    precondition(left.tabBar.superview == nil && bar.frame == toolbar.tabArea)
}
