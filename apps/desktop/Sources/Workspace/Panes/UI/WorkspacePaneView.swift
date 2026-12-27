import AppKit

/// The same parent holds every tile. A swap changes frames without detaching either text view.
final class WorkspacePaneView: NSView {
    weak var owner: WorkspaceWindow?
    private(set) var tiles: [UUID: PaneTile] = [:]
    private var dividers: [UUID: PaneDividerView] = [:]
    let preview = PanePreview()
    let tabBar = WorkspaceTabBar()
    var tabs: [UUID: PaneHeader] { tabBar.tabs }
    override var isFlipped: Bool { true }
    var paneBounds: CGRect { bounds }

    init() {
        super.init(frame: .zero)
        registerForDraggedTypes([WorkspaceSidebar.dragType])
        preview.isHidden = true
        addSubview(preview)
    }

    required init?(coder: NSCoder) { nil }

    func updateTabStatus() {
        guard let owner else { return }
        tabBar.updateStatus(in: owner)
    }

    // A saved edit can rename another view's ancestors. Pins also affect document roots.
    func refreshNavigation() {
        guard let owner else { return }
        let focused = owner.paneLayout.tabs.filter { owner.panes.contents[$0.active]?.editor.focusID != nil }
        if !focused.isEmpty {
            let duplicates = owner.ambiguousTabNames()
            for tab in focused { tabs[tab.id]?.showTab(tab, in: owner, duplicates: duplicates) }
        }
        for id in owner.paneLayout.activeTab?.panes ?? [] { tiles[id]?.refreshPath(in: owner) }
    }

    func render(in owner: WorkspaceWindow) {
        self.owner = owner
        let model = owner.paneLayout
        let open = Set(model.panes)
        for (id, tile) in tiles {
            tile.detachUnlessShowing(owner.paneScroll(id))
            guard !open.contains(id) else { continue }
            tile.removeFromSuperview()
            tiles[id] = nil
        }
        tabBar.render(in: owner)
        if let tab = model.activeTab {
            let panes = tab.panes
            for id in panes {
                guard let scroll = owner.paneScroll(id) else { continue }
                let tile = tiles[id] ?? PaneTile(id, in: self)
                if tile.superview == nil {
                    tiles[id] = tile
                    addSubview(tile, positioned: .below, relativeTo: preview)
                }
                tile.show(scroll, in: owner, active: id == tab.active,
                          singlePane: panes.count == 1, zoomed: tab.zoomed == id)
            }
        }
        positionPanes()
        owner.commentUI.updateTiles()
    }

    override func layout() {
        super.layout()
        positionPanes()
    }

    func positionPanes() {
        guard let owner else { return }
        let geometry = owner.paneLayout.geometry(in: paneBounds)
        for (id, tile) in tiles {
            guard let frame = geometry.frames[id] else {
                tile.isHidden = true
                continue
            }
            if tile.frame != frame { tile.frame = frame }
            tile.placeContent()
            tile.isHidden = false
        }
        let ids = Set(geometry.dividers.map(\.id))
        for (id, view) in dividers where !ids.contains(id) {
            view.removeFromSuperview()
            dividers[id] = nil
        }
        for divider in geometry.dividers {
            let line = dividers[divider.id] ?? PaneDividerView(divider, in: self)
            if line.superview == nil {
                dividers[divider.id] = line
                addSubview(line, positioned: .below, relativeTo: preview)
            }
            line.show(divider)
        }
    }
}

final class PaneTile: NSView {
    let header: PaneHeader
    let commentButton = WorkspaceButton()
    let commentHost = NSView()
    private let divider = NSBox()
    private weak var scroll: NSScrollView?
    override var isFlipped: Bool { true }

    init(_ id: UUID, in host: WorkspacePaneView) {
        header = PaneHeader(id, in: host, tab: false)
        super.init(frame: .zero)
        addSubview(header)
        commentButton.isBordered = false
        commentButton.image = NSImage(systemSymbolName: "bubble.left", accessibilityDescription: nil)
        commentButton.imagePosition = .imageLeading
        commentButton.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        commentButton.font = .r6Font(ofSize: 12, weight: .medium)
        commentButton.contentTintColor = .padoSecondary
        commentButton.target = self
        commentButton.action = #selector(openComments)
        addSubview(commentButton)
        commentHost.isHidden = true
        addSubview(commentHost)
        divider.boxType = .separator
        divider.isHidden = true
        addSubview(divider)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func openComments() {
        guard let owner = header.host?.owner, !isHidden, commentHost.isHidden,
              !owner.importing, owner.window?.attachedSheet == nil, !owner.panes.switching else { return }
        let id = header.id
        if owner.paneLayout.activePane != id { owner.performPaneAction(.activate(id)) }
        guard owner.paneLayout.activePane == id, owner.paneView.tiles[id] === self else { return }
        owner.toggleComments(nil)
    }

    func showComments(count: Int, expanded: Bool) {
        assert(count >= 0)
        let title = "댓글 \(count)"
        guard commentButton.title != title || commentHost.isHidden == expanded else { return }
        commentButton.title = title
        commentButton.toolTip = "문서 댓글 보기 · 진행 중 \(count)개"
        commentButton.setAccessibilityLabel(commentButton.toolTip)
        commentButton.isHidden = expanded
        commentHost.isHidden = !expanded
        placeContent()
    }

    func detachUnlessShowing(_ current: NSScrollView?) {
        if let scroll, scroll !== current {
            if scroll.superview === self { scroll.removeFromSuperview() }
            self.scroll = nil
        }
    }

    func refreshPath(in owner: WorkspaceWindow) {
        guard let path = header.breadcrumb?.update(in: owner), header.toolTip != path else { return }
        header.toolTip = path
        header.setAccessibilityLabel("패널 " + path)
        setAccessibilityLabel(path)
    }

    func show(_ view: NSScrollView, in owner: WorkspaceWindow, active: Bool, singlePane: Bool, zoomed: Bool) {
        header.showPane(active: active, singlePane: singlePane, zoomed: zoomed)
        refreshPath(in: owner)
        if scroll !== view {
            scroll = view
            addSubview(view, positioned: .below, relativeTo: header)
            view.autoresizingMask = []
        }
        needsDisplay = true
        needsLayout = true
    }

    func placeContent() {
        let (top, body) = bounds.divided(atDistance: 28, from: .minYEdge)
        header.frame = top
        guard !body.isEmpty else { return }
        let editor: CGRect
        if commentHost.isHidden {
            let (footer, rest) = body.divided(atDistance: 26, from: .maxYEdge)
            let width = min(footer.width, ceil(commentButton.fittingSize.width) + 12)
            commentButton.frame = CGRect(x: max(0, footer.maxX - width - 6), y: footer.minY,
                                         width: width, height: footer.height)
            editor = rest
            divider.isHidden = true
        } else {
            editor = placeComments(in: body)
        }
        let covered = !commentHost.isHidden && commentHost.frame == body
        if scroll?.isHidden != covered { scroll?.isHidden = covered }
        if scroll?.frame != editor { scroll?.frame = editor }
    }

    private func placeComments(in body: CGRect) -> CGRect {
        let beside = body.width >= 680
        // A short split can fit only the conversation. Keep the hidden editor's viewport intact.
        if !beside && body.height < 224 {
            commentHost.frame = body
            divider.isHidden = true
            return body
        }
        let edge: CGRectEdge = beside ? .maxXEdge : .maxYEdge
        let width = min(CommentPanel.width, floor(body.width * 0.4))
        let height = min(body.height - 49, max(216, floor(body.height * 0.45)))
        let (comments, rest) = body.divided(atDistance: beside ? width : height, from: edge)
        commentHost.frame = comments
        let (line, editor) = rest.divided(atDistance: 1, from: edge)
        divider.frame = line
        divider.isHidden = false
        assert(!comments.intersects(editor))
        return editor
    }

    override func draw(_ dirtyRect: NSRect) {
        (header.singlePane ? NSColor.padoPaper : NSColor.padoSidebar).setFill()
        bounds.fill()
    }
}
