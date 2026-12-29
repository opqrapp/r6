import AppKit

/// The same parent holds every tile. A swap changes frames without detaching either text view.
final class WorkspacePaneView: NSView {
    weak var owner: WorkspaceWindow?
    private(set) var tiles: [UUID: PaneTile] = [:]
    private var dividers: [UUID: PaneDividerView] = [:]
    let preview = PanePreview()
    let toolbar = WorkspacePaneTools()
    var tabBar: WorkspaceTabBar {
        guard let pane = owner?.paneLayout.activePane, let tile = tiles[pane] else { return toolbar.emptyBar }
        return tile.tabBar
    }
    var tabs: [UUID: PaneHeader] {
        Dictionary(uniqueKeysWithValues: tiles.values.flatMap { $0.tabBar.tabs.map { ($0.key, $0.value) } })
    }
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
        let headers = tabs
        for tab in owner.paneLayout.tabs { headers[tab.id]?.updateTabStatus(tab, in: owner) }
        toolbar.updateList(in: owner)
    }

    // A saved edit can rename another view's ancestors. Pins also affect document roots.
    func refreshNavigation() {
        guard let owner else { return }
        let focused = owner.paneLayout.tabs.filter { owner.panes.contents[$0.id]?.editor.focusID != nil }
        if !focused.isEmpty {
            let duplicates = owner.duplicateTabTitles()
            let headers = tabs
            for tab in focused { headers[tab.id]?.showTab(tab, in: owner, duplicateTitle: duplicates[tab.id]) }
        }
        for tile in tiles.values { tile.refreshPath(in: owner) }
    }

    func render(in owner: WorkspaceWindow) {
        self.owner = owner
        let model = owner.paneLayout
        for (id, tile) in tiles {
            let group = model.group(id)
            tile.detachUnlessShowing(group.flatMap { owner.paneScroll($0.active) })
            guard group == nil else { continue }
            tile.tabBar.removeFromSuperview()
            tile.removeFromSuperview()
            tiles[id] = nil
        }
        toolbar.render(in: owner)
        let duplicates = owner.duplicateTabTitles()
        for group in model.groups {
            guard let scroll = owner.paneScroll(group.active) else { continue }
            let tile = tiles[group.id] ?? PaneTile(group.id, in: self)
            if tile.superview == nil {
                tiles[group.id] = tile
                addSubview(tile, positioned: .below, relativeTo: preview)
            }
            tile.tabBar.render(group, in: owner, duplicates: duplicates)
            tile.show(scroll, in: owner, group: group)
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
        let strips = titlebarFrames(for: geometry)
        for (id, tile) in tiles {
            let bar = tile.tabBar
            if let strip = strips[id] {
                if bar.superview !== toolbar { toolbar.addSubview(bar) }
                bar.place(in: strip)
            } else if bar.superview !== tile {
                tile.addSubview(bar)
            }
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

    // Keep the top row aligned, with room for two tabs when present and a window drag area.
    private func titlebarFrames(for geometry: PaneGeometry) -> [UUID: CGRect] {
        let area = toolbar.tabArea
        guard !area.isEmpty, let window, toolbar.window === window else { return [:] }
        var strips = [UUID: CGRect]()
        for (id, frame) in geometry.frames where frame.minY == paneBounds.minY {
            let x = convert(frame.origin, to: toolbar).x
            let column = CGRect(x: x, y: area.minY, width: frame.width, height: area.height)
            let strip = area.intersection(column)
            guard let bar = tiles[id]?.tabBar, strip.width >= bar.minimumTitlebarWidth else { return [:] }
            strips[id] = strip
        }
        return strips
    }
}

final class PaneTile: NSView {
    private static let tabHeight: CGFloat = 34
    private static let pathHeight: CGFloat = 28
    let tabBar: WorkspaceTabBar
    let header: PaneHeader
    private(set) lazy var star = PaneButton("star", "즐겨찾기에 추가") { [weak self] in
        self?.activate()?.toggleCurrentPin(nil)
    }
    private(set) lazy var completedRows = PaneCompletedRows(toggleRows: { [weak self] in
        self?.activate()?.toggleCompletedRows(nil)
    }, showRows: { [weak self] in self?.showCompletedRows() })
    let commentButton = WorkspaceButton()
    let publication = PublicationButton()
    let commentHost = NSView()
    private let divider = NSBox()
    private weak var privateForm: PrivateTabForm?
    private weak var scroll: NSScrollView?
    override var isFlipped: Bool { true }

    init(_ id: UUID, in host: WorkspacePaneView) {
        tabBar = WorkspaceTabBar(pane: id)
        header = PaneHeader(id, in: host, tab: false)
        super.init(frame: .zero)
        addSubview(tabBar)
        addSubview(header)
        star.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        header.addSubview(star)
        header.addSubview(completedRows.toggle)
        addSubview(completedRows, positioned: .below, relativeTo: header)
        commentButton.isHidden = true
        commentButton.isBordered = false
        commentButton.image = NSImage(systemSymbolName: "bubble.left", accessibilityDescription: nil)
        commentButton.imagePosition = .imageLeading
        commentButton.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        commentButton.font = .r6Font(ofSize: 12, weight: .medium)
        commentButton.contentTintColor = .padoSecondary
        commentButton.target = self
        commentButton.action = #selector(openComments)
        header.addSubview(commentButton)
        publication.target = self
        publication.action = #selector(openPublication)
        header.addSubview(publication)
        commentHost.isHidden = true
        addSubview(commentHost)
        divider.boxType = .separator
        divider.isHidden = true
        addSubview(divider)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshHeaderBackground),
                                               name: AppSettings.changed, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func refreshHeaderBackground() {
        setNeedsDisplay(header.frame)
    }

    private func activate() -> WorkspaceWindow? {
        let id = header.id
        guard let owner = header.host?.owner, !isHidden, !header.isHidden,
              !owner.importing, owner.window?.attachedSheet == nil, !owner.panes.switching,
              let tab = owner.paneLayout.group(id)?.active else { return nil }
        if owner.paneLayout.activePane != id { owner.performPaneAction(.activate(id)) }
        guard owner.paneLayout.activePane == id, owner.paneLayout.activeTab?.id == tab,
              owner.paneView.tiles[id] === self else { return nil }
        return owner
    }

    @objc private func openComments() {
        guard !commentButton.isHidden, let owner = activate() else { return }
        // Activation can refresh the count from another workspace.
        guard !commentButton.isHidden else { return }
        owner.commentUI.showList()
    }

    @objc private func openPublication() {
        guard !publication.isHidden, header.host?.owner?.editor?.hasMarkedText() != true,
              header.host?.owner?.commentUI.isComposing != true, let owner = activate() else { return }
        publication.present(in: owner)
    }

    private var showsDraft = false

    func showComments(count: Int, expanded: Bool, draft: Bool = false) {
        assert(count >= 0)
        let title = count > 0 ? String(count) : ""
        let expansionChanged = commentHost.isHidden == expanded
        guard commentButton.title != title || expansionChanged || showsDraft != draft else { return }
        showsDraft = draft
        commentButton.image = NSImage(systemSymbolName: draft ? "square.and.pencil" : "bubble.left",
                                      accessibilityDescription: nil)
        commentButton.title = title
        commentButton.toolTip = "토의 보기 · 진행 중 \(count)개" + (draft ? " · 초안 있음" : "")
        commentButton.setAccessibilityLabel(commentButton.toolTip)
        commentButton.isHidden = expanded || (count == 0 && !draft)
        header.needsLayout = true
        guard expansionChanged else { return }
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
        guard let path = header.breadcrumb?.update(in: owner, star: star), header.toolTip != path else { return }
        header.toolTip = path
        header.setAccessibilityLabel("패널 " + path)
        setAccessibilityLabel(path)
    }

    private func showCompletedRows() {
        guard let owner = activate(), let editor = owner.editor else { return }
        editor.setHidesCompletedRows(false)
        if let responder = contentResponder(for: editor) { window?.makeFirstResponder(responder) }
    }

    func show(_ view: NSScrollView, in owner: WorkspaceWindow, group: PaneGroup) {
        let layout = owner.paneLayout
        header.showPane(active: layout.activePane == group.id, singlePane: layout.groups.count == 1)
        if let editor = owner.panes.contents[group.active]?.editor { completedRows.update(from: editor) }
        refreshPath(in: owner)
        let content = owner.panes.contents[group.active]
        let session = content?.session
        star.isHidden = content.map { $0.session.isPrivateTab && $0.space.draft($0.session.id) == nil } ?? false
        let form = session?.privateForm
        let active = form?.editor === owner.panes.contents[group.active]?.editor ? form : nil
        if privateForm !== active {
            if privateForm?.superview === self { privateForm?.removeFromSuperview() }
            privateForm = active
            if let active { addSubview(active) }
        }
        if scroll !== view {
            scroll = view
            addSubview(view, positioned: .below, relativeTo: header)
            view.autoresizingMask = []
        }
        needsDisplay = true
        needsLayout = true
    }

    func placeContent() {
        let local = tabBar.superview === self
        let (strip, rest) = bounds.divided(atDistance: local ? Self.tabHeight : 0, from: .minYEdge)
        if local { tabBar.place(in: strip) }
        guard !rest.isEmpty else { return }
        let document = commentHost.isHidden ? rest : placeComments(in: rest)
        let covered = !commentHost.isHidden && commentHost.frame == rest
        let (top, body) = document.divided(atDistance: Self.pathHeight, from: .minYEdge)
        let editor = privateForm?.place(in: body) ?? body
        header.isHidden = covered
        header.frame = top
        divider.isHidden = commentHost.isHidden || covered
        let hideScroll = covered || completedRows.scopeIsEmpty
        if scroll?.isHidden != hideScroll { scroll?.isHidden = hideScroll }
        if scroll?.frame != editor { scroll?.frame = editor }
        completedRows.frame = editor
        completedRows.isHidden = covered || !completedRows.scopeIsEmpty
    }

    private func placeComments(in content: CGRect) -> CGRect {
        let available = content.width - PaneLayout.minimumSize.width - 1
        guard available >= CommentPanel.minimumWidth else {
            // Preserve the covered editor's viewport until the panel closes.
            commentHost.frame = content
            return content
        }
        let preferred = max(CommentPanel.regularWidth, floor(content.width * 0.4))
        let width = min(available, preferred, CommentPanel.width)
        let (comments, rest) = content.divided(atDistance: width, from: .maxXEdge)
        commentHost.frame = comments
        let (line, document) = rest.divided(atDistance: 1, from: .maxXEdge)
        divider.frame = line
        assert(document.width >= PaneLayout.minimumSize.width && !comments.intersects(document))
        return document
    }

    override func draw(_ dirtyRect: NSRect) {
        (header.singlePane ? NSColor.padoPaper : NSColor.padoSidebar).setFill()
        bounds.fill()
        if let scroll {
            scroll.backgroundColor.setFill()
            header.frame.fill()
        }
    }
}
