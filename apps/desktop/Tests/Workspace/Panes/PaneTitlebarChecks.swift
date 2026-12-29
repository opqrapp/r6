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
        precondition(strip.frame == toolbar.tabArea && toolbar.bounds.width == area.width)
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
    let presence = owner.detail.presence
    presence.configure(email: "me@example.invalid", role: "owner")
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
        precondition(presence.avatars.superview === right.header)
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
    precondition(presence.avatars.superview === left.header)
    checkDocumentButtons(in: right, visibleCount: 1)
    right.commentButton.performClick(nil)
    checkOpenCommentLayout(in: right)
    precondition(presence.avatars.superview === right.header)
    precondition(owner.editor === editor && bar.superview === toolbar && !editor.isHiddenOrHasHiddenAncestor)
    checkDocumentButtons(in: left, visibleCount: 1)

    // The last point of available editor width decides whether the header stays visible.
    for width: CGFloat in [441, 440, 441] {
        let x = host.bounds.maxX - width - cut.frame.width / 2
        precondition(host.resize(cut, at: CGPoint(x: x, y: 0)))
        checkOpenCommentLayout(in: right)
        precondition(right.bounds.width == width && bar.superview === toolbar)
        precondition(presence.avatars.isHiddenOrHasHiddenAncestor == (width < 441))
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
    checkFullHeightSidebars(owner)
}

@MainActor
private func checkFullHeightSidebars(_ owner: WorkspaceWindow) {
    let key = SidebarLayoutModel.defaultsKey
    let saved = UserDefaults.standard.object(forKey: key)
    defer { UserDefaults.standard.set(saved, forKey: key) }
    let window = owner.window!
    let root = window.contentView!
    let host = owner.paneView
    let toolbar = host.toolbar
    let line = toolbar.superview!.subviews.compactMap { $0 as? NSBox }.first { $0.boxType == .separator }!
    let tools = toolbar.subviews.compactMap { $0 as? NSStackView }.first!
    let editor = owner.editor!
    let selection = editor.selectedRange()
    window.subtitle = "문서 저장 알림"
    func frame(_ view: NSView) -> CGRect { view.convert(view.bounds, to: nil) }
    func checkAccount(right: Bool) {
        let account = owner.detail.account
        let box = frame(account)
        let point = CGPoint(x: box.midX, y: box.midY)
        precondition(box.size == CGSize(width: 34, height: 34))
        precondition(box.maxX == frame(root).maxX - 5 && box.midY == frame(toolbar).midY)
        precondition(frame(tools).maxX == (right ? frame(toolbar).maxX - 10 : box.minX - 6))
        precondition(root.hitTest(root.superview!.convert(point, from: nil)) === account)
        precondition(host.dropBar(at: point) == nil)
    }
    func check(left: Bool, right: Bool) {
        root.layoutSubtreeIfNeeded()
        checkAccount(right: right)
        let bounds = frame(root)
        let detail = frame(owner.detail)
        let title = frame(toolbar)
        let bottom = line.superview!.convert(line.alignmentRect(forFrame: line.frame), to: nil)
        precondition(title.maxY == bounds.maxY && title.minY == detail.maxY)
        precondition(title.minX == detail.minX && title.maxX == detail.maxX)
        precondition(bottom.minX == detail.minX && bottom.maxX == detail.maxX)
        precondition(bottom.maxY == detail.minY && bottom.minY == bounds.minY + 28)
        precondition(frame(owner.detail.notice).minX >= detail.minX && frame(owner.syncUI.button).maxX <= detail.maxX)
        precondition(host.tabBar.superview === toolbar && host.tabBar.frame == toolbar.tabArea)
        precondition(toolbar.tabArea.minX == (left ? 0 : 88))
        let first = CGPoint(x: frame(host.tabBar).minX + 5, y: title.midY)
        precondition(host.dropBar(at: first)?.0 === host.tabBar)
        precondition(owner.editor === editor && editor.selectedRange() == selection)

        for side in SidebarSide.allCases {
            let item = side == .left ? owner.dock.leftItem! : owner.sidebarItem!
            let shown = side == .left ? left : right
            precondition(item.isCollapsed == !shown)
            guard shown else {
                precondition(side == .left ? detail.minX == bounds.minX : detail.maxX == bounds.maxX)
                continue
            }
            let column = frame(item.viewController.view)
            let tools = frame(side == .left ? owner.rail.left : owner.rail.right)
            let panel = frame(owner.dock.column(side))
            precondition(column.minY == bounds.minY && column.maxY == bounds.maxY)
            precondition(column.contains(tools) && tools.minY == bounds.minY)
            precondition(panel.minY == detail.minY && panel.maxY == detail.maxY)
            precondition(panel.minX == column.minX && panel.maxX == column.maxX)
            precondition(side == .left ? column.maxX <= detail.minX : column.minX >= detail.maxX)
            let dragPoint = CGPoint(x: column.midX, y: title.midY)
            precondition(host.dropBar(at: dragPoint) == nil)
            precondition(root.hitTest(root.superview!.convert(dragPoint, from: nil)) is WorkspaceTitlebar)
        }
    }
    owner.showPanel(.pins)
    check(left: false, right: true)
    owner.movePanel(.favorites, to: .full(.left))
    check(left: true, right: true)
    let rails = [owner.rail.left, owner.rail.right]
    let positions = rails.map { frame($0) }
    for visible in [false, true] {
        owner.toggleNavigation(nil)
        check(left: visible, right: visible)
        precondition(rails.map { frame($0) } == positions)
    }
    owner.rail.explorer.performClick(nil)
    check(left: true, right: false)

    // At minimum width only sharing stays next to the account in the title bar.
    let presence = owner.detail.presence
    window.setContentSize(window.contentMinSize)
    root.layoutSubtreeIfNeeded()
    let split = (window.contentViewController!.children[0] as! NSSplitViewController).splitView
    // A sidebar divider can overlay the document. Let the split view enforce
    // the minimum instead of subtracting its painted width from the column.
    split.setPosition(split.bounds.maxX - 320, ofDividerAt: 0)
    root.layoutSubtreeIfNeeded()
    precondition(toolbar.bounds.width == 320 && host.tabBar.superview !== toolbar)
    let tile = host.tiles[owner.paneLayout.activePane!]!
    precondition(presence.avatars.superview === tile.header && !presence.avatars.isHiddenOrHasHiddenAncestor)
    precondition(frame(tile.header).contains(frame(presence.avatars)) && frame(presence.avatars).width == 26)
    let share = frame(presence.share)
    precondition(frame(toolbar).contains(share) && share.width >= 26)
    let point = CGPoint(x: share.midX, y: share.midY)
    precondition(root.hitTest(root.superview!.convert(point, from: nil)) === presence.share)
    checkAccount(right: false)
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
    let last: CGRect
    if let visibleCount {
        let bubble = frame(comments)
        precondition(tile.commentHost.isHidden && comments.title == (visibleCount == 0 ? "" : String(visibleCount)))
        precondition(completed.maxX <= bubble.minX)
        last = bubble
        precondition(comments.accessibilityLabel()?.contains("토의") == true)
    } else {
        precondition(comments.isHidden)
        last = completed
    }
    if tile.publication.isHidden {
        precondition(last.maxX >= header.maxX - 16)
    } else {
        let publish = frame(tile.publication)
        precondition(last.maxX <= publish.minX && publish.maxX >= header.maxX - 16)
        precondition(tile.publication.accessibilityLabel()?.contains("게시") == true)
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
