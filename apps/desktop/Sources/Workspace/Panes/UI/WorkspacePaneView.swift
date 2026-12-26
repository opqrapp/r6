import AppKit

/// The same parent holds every tile. A swap changes frames without detaching either text view.
final class WorkspacePaneView: NSView {
    weak var owner: WorkspaceWindow?
    private(set) var tiles: [UUID: PaneTile] = [:]
    private(set) var tabs: [UUID: PaneHeader] = [:]
    private var dividers: [UUID: PaneDividerView] = [:]
    let preview = PanePreview()
    private lazy var plus = PaneButton("plus", "새 탭 (⌘T)") { [weak self] in self?.owner?.performPaneAction(.newTab) }
    private lazy var list = PaneButton("chevron.down", "탭 및 패널 목록") { [weak self] in self?.showList() }
    private lazy var right = PaneButton("rectangle.split.2x1", "오른쪽으로 분할 (⌘D)") { [weak self] in
        self?.split(.right)
    }
    private lazy var down = PaneButton("rectangle.split.1x2", "아래로 분할") { [weak self] in
        self?.split(.down)
    }
    private let pending = NSTextField(labelWithString: "문서 선택…")
    var isPicking = false {
        didSet {
            pending.isHidden = !isPicking
            needsLayout = true
        }
    }
    var newTabAnchor: NSView? { window == nil ? nil : plus }
    override var isFlipped: Bool { true }
    var paneBounds: CGRect { bounds.divided(atDistance: 32, from: .minYEdge).remainder }

    init() {
        super.init(frame: .zero)
        registerForDraggedTypes([WorkspaceSidebar.dragType])
        pending.font = .systemFont(ofSize: 12, weight: .medium)
        pending.isHidden = true
        addSubview(right)
        addSubview(down)
        addSubview(plus)
        addSubview(list)
        addSubview(pending)
        preview.isHidden = true
        addSubview(preview)
    }

    required init?(coder: NSCoder) { nil }

    override func swipe(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard point.y < paneBounds.minY, abs(event.deltaX) > abs(event.deltaY) else {
            super.swipe(with: event)
            return
        }
        owner?.performPaneAction(.nextTab(event.deltaX < 0))
    }

    private func split(_ direction: PaneDirection) {
        guard let id = owner?.paneLayout.activePane else { return }
        owner?.performPaneAction(.split(id, direction))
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
        let ids = Set(model.tabs.map(\.id))
        for (id, item) in tabs where !ids.contains(id) {
            item.removeFromSuperview()
            tabs[id] = nil
        }
        let single = open.count == 1
        right.isHidden = !single
        down.isHidden = !single
        for tab in model.tabs {
            let header = tabs[tab.id] ?? PaneHeader(tab.id, in: self, tab: true)
            if header.superview == nil {
                tabs[tab.id] = header
                addSubview(header, positioned: .below, relativeTo: preview)
            }
            let panes = tab.panes
            let count = panes.count > 1 ? "  ·  \(panes.count)" : ""
            header.show(owner.paneTitle(tab.active) + count, active: model.activeTab?.id == tab.id)
            guard tab.id == model.activeTab?.id else { continue }
            let canFloat = tab.tiled.leaves.count > 1
            for (index, id) in panes.enumerated() {
                guard let scroll = owner.paneScroll(id) else { continue }
                let tile = tiles[id] ?? PaneTile(id, in: self)
                if tile.superview == nil {
                    tiles[id] = tile
                    addSubview(tile, positioned: .below, relativeTo: preview)
                }
                let floating = tab.floating[id] != nil
                tile.header.isHidden = single
                tile.header.canFloat = floating || canFloat
                tile.show(scroll, title: owner.paneTitle(id), active: id == tab.active, floating: floating,
                          zoomed: tab.zoomed == id, index: index)
            }
        }
        positionPanes()
        layoutTabs()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        positionPanes()
        layoutTabs()
    }

    private func layoutTabs() {
        guard let model = owner?.paneLayout, let active = model.activeTab,
              let index = model.tabs.firstIndex(where: { $0.id == active.id }) else { return }
        let reserved: CGFloat = (isPicking ? 145 : 65) + (right.isHidden ? 0 : 54)
        right.frame = CGRect(x: bounds.width - 85, y: 3, width: 26, height: 26)
        down.frame = CGRect(x: bounds.width - 58, y: 3, width: 26, height: 26)
        let space = max(0, bounds.width - reserved)
        let count = min(model.tabs.count, max(1, Int(space / 104)))
        let start = max(0, min(index - count / 2, model.tabs.count - count))
        let width = min(204, floor(space / CGFloat(count)))
        var x: CGFloat = 0
        for (i, tab) in model.tabs.enumerated() {
            guard let header = tabs[tab.id] else { continue }
            header.isHidden = !(start..<(start + count)).contains(i)
            guard !header.isHidden else { continue }
            header.frame = CGRect(x: x, y: 0, width: width, height: 32)
            x += width
        }
        plus.frame = CGRect(x: x + 3, y: 3, width: 26, height: 26)
        pending.frame = CGRect(x: x + 33, y: 8, width: 77, height: 18)
        list.frame = CGRect(x: bounds.width - 31, y: 3, width: 26, height: 26)
        let minimized = !active.minimized.isEmpty
        list.contentTintColor = minimized ? .controlAccentColor : .secondaryLabelColor
        list.toolTip = minimized ? "탭 및 패널 목록 · 최소화된 패널 \(active.minimized.count)개" : "탭 및 패널 목록"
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

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        CGRect(x: 0, y: 31, width: bounds.width, height: 1).fill()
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
