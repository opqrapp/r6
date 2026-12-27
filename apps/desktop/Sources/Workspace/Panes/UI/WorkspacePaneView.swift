import AppKit

/// The same parent holds every tile. A swap changes frames without detaching either text view.
final class WorkspacePaneView: NSView {
    weak var owner: WorkspaceWindow?
    private(set) var tiles: [UUID: PaneTile] = [:]
    private var dividers: [UUID: PaneDividerView] = [:]
    let preview = PanePreview()
    let tabBar = WorkspaceTabBar()
    var tabs: [UUID: PaneHeader] { tabBar.tabs }
    var newTabAnchor: NSView? { tabBar.window == nil ? nil : tabBar.plus }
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

    // An edit in a second view can rename the branch another tab is focused on.
    func refreshFocusedTitles() {
        guard let owner else { return }
        let focused = owner.paneLayout.tabs.filter { owner.panes.contents[$0.active]?.editor.focusID != nil }
        if !focused.isEmpty {
            let duplicates = owner.ambiguousTabNames()
            for tab in focused { tabs[tab.id]?.showTab(tab, in: owner, duplicates: duplicates) }
        }
        for (id, tile) in tiles where !tile.header.isHidden && owner.panes.contents[id]?.editor.focusID != nil {
            let title = owner.paneTitle(id)
            tile.header.title.stringValue = title
            tile.header.toolTip = title
            tile.header.setAccessibilityLabel("패널 " + title)
            tile.setAccessibilityLabel(title)
        }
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
            let canFloat = tab.tiled.leaves.count > 1
            for (index, id) in panes.enumerated() {
                guard let scroll = owner.paneScroll(id) else { continue }
                let tile = tiles[id] ?? PaneTile(id, in: self)
                if tile.superview == nil {
                    tiles[id] = tile
                    addSubview(tile, positioned: .below, relativeTo: preview)
                }
                let floating = tab.floating[id] != nil
                tile.header.isHidden = panes.count == 1
                tile.header.canFloat = floating || canFloat
                tile.show(scroll, title: owner.paneTitle(id), active: id == tab.active, floating: floating,
                          zoomed: tab.zoomed == id, index: index)
            }
        }
        positionPanes()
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
        // Floating tiles sit above dividers. Changing this order must not resign first responder.
        let views = subviews
        if zip(views, views.dropFirst()).contains(where: { $0.tag > $1.tag }) {
            sortSubviews({ first, last, _ in
                MainActor.assumeIsolated {
                    if first.tag == last.tag { return .orderedSame }
                    return first.tag < last.tag ? .orderedAscending : .orderedDescending
                }
            }, context: nil)
        }
    }
}

final class PaneTile: NSView {
    let header: PaneHeader
    private weak var scroll: NSScrollView?
    private let handle: PaneGrip
    private var order = 0
    override var tag: Int { order }
    override var isFlipped: Bool { true }

    init(_ id: UUID, in host: WorkspacePaneView) {
        header = PaneHeader(id, in: host, tab: false)
        handle = PaneGrip(id, in: host)
        super.init(frame: .zero)
        addSubview(header)
        addSubview(handle)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { nil }

    func detachUnlessShowing(_ current: NSScrollView?) {
        if let scroll, scroll !== current {
            if scroll.superview === self { scroll.removeFromSuperview() }
            self.scroll = nil
        }
    }

    func show(_ view: NSScrollView, title: String, active: Bool, floating: Bool, zoomed: Bool, index: Int) {
        order = floating ? index + 2 : 0
        handle.isHidden = !floating || zoomed
        header.show(title, active: active, floating: floating, zoomed: zoomed)
        setAccessibilityLabel(title)
        if scroll !== view {
            scroll = view
            addSubview(view, positioned: .below, relativeTo: header)
            view.autoresizingMask = []
        }
        needsDisplay = true
        needsLayout = true
    }

    func placeContent() {
        let content = handle.isHidden ? bounds : bounds.insetBy(dx: 1, dy: 1)
        let (top, body) = content.divided(atDistance: header.isHidden ? 0 : 28, from: .minYEdge)
        header.frame = top
        if scroll?.frame != body { scroll?.frame = body }
        handle.frame = CGRect(x: bounds.maxX - 17, y: bounds.maxY - 17, width: 16, height: 16)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        if !handle.isHidden {
            NSColor.secondaryLabelColor.setStroke()
            NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
        }
    }
}
