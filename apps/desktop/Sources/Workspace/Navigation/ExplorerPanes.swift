import AppKit

/// Layout changes reuse both scroll views. Only expanding a workspace row can request a preview.
final class ExplorerPanes: NSView {
    private enum Key {
        static let pinsFirst = "r6.explorer.pinsFirst"
        static let pinHeight = "r6.explorer.pinHeight"
        static let treeClosed = "r6.explorer.treeClosed"
        static let pinsOpen = "r6.explorer.pinsOpen"
    }

    let tree: WorkspaceSidebar
    let list = NavigationList()
    let treeHeader = ExplorerHeader(title: "워크스페이스")
    let pinHeader = ExplorerHeader(title: "바로가기")
    let divider = ExplorerDivider(frame: .zero)
    let refresh = WorkspaceButton()
    let shares = WorkspaceButton()
    let locate = WorkspaceButton()
    let star = WorkspaceButton()
    let hint = NSTextField(labelWithString: "별표를 눌러 추가하세요")
    private let scroll = NSScrollView()
    private let separator = NSBox()
    private let preview = NSBox()
    private let defaults: UserDefaults
    private var hasPinState = false
    private var pinHeight: CGFloat
    private var resizing: CGFloat?
    private let row = SidebarLayout.rowHeight
    private var available: CGFloat { max(0, bounds.height - 2 * row - 1) }
    private var canResize: Bool { treeHeader.expanded && pinHeader.expanded && available > 2 * row }

    override var isFlipped: Bool { true }

    init(name: String, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        tree = WorkspaceSidebar(name: name)
        let height = defaults.double(forKey: Key.pinHeight)
        pinHeight = height.isFinite && height >= row ? height : 4 * row
        super.init(frame: NSRect(x: 0, y: 0, width: 232, height: 600))
        setAccessibilityLabel("탐색기")
        treeHeader.expanded = !defaults.bool(forKey: Key.treeClosed)
        pinHeader.expanded = defaults.bool(forKey: Key.pinsOpen)
        hasPinState = defaults.object(forKey: Key.pinsOpen) != nil
        pinHeader.isFirst = defaults.bool(forKey: Key.pinsFirst)
        treeHeader.isFirst = !pinHeader.isFirst

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.lineBreakMode = .byTruncatingTail
        for button in [locate, refresh, shares, star] {
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.symbolConfiguration = .init(pointSize: 11, weight: .medium)
            button.contentTintColor = .secondaryLabelColor
            button.refusesFirstResponder = true
        }
        locate.image = NSImage(systemSymbolName: "scope", accessibilityDescription: nil)
        locate.toolTip = "탐색기에서 보기"
        locate.setAccessibilityLabel(locate.toolTip)
        shares.image = NSImage(systemSymbolName: "person.2", accessibilityDescription: nil)
        shares.contentTintColor = .controlAccentColor
        shares.isHidden = true
        refresh.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        refresh.isHidden = true
        separator.boxType = .separator
        separator.setAccessibilityElement(false)
        preview.boxType = .custom
        preview.fillColor = .controlAccentColor.withAlphaComponent(0.15)
        preview.borderColor = .controlAccentColor
        preview.borderWidth = 1
        preview.isHidden = true
        preview.setAccessibilityElement(false)
        for view in [treeHeader, tree, pinHeader, scroll, hint, refresh, shares, locate, star,
                     separator, divider, preview] { addSubview(view) }
        for header in [treeHeader, pinHeader] {
            header.onToggle = { [weak self, weak header] in
                if let header { self?.setOpen(header, !header.expanded) }
            }
            header.onMove = { [weak self] in self?.swap() }
            header.onDrag = { [weak self, weak header] point in
                if let header { self?.drag(header, to: point, commit: false) }
            }
            header.onDrop = { [weak self, weak header] point in
                if let header { self?.drag(header, to: point, commit: true) }
            }
        }
        divider.onResize = { [weak self] in self?.resize(to: $0) }
        divider.onResizeEnd = { [weak self] in self?.finishResize() }
        divider.onEqualize = { [weak self] in
            guard let self else { return }
            resizing = floor(available / 2)
            finishResize()
        }
        divider.onStep = { [weak self] step in
            guard let self else { return }
            resizing = clampedHeight(pinHeight) + (pinHeader.isFirst ? step : -step) * row
            finishResize()
        }
        updateVisibility()
    }

    required init?(coder: NSCoder) { nil }

    func update(_ pins: [SidebarDestination], current: SidebarTarget?) {
        if !hasPinState {
            pinHeader.expanded = !pins.isEmpty
            hasPinState = true
        }
        list.show(pins, current: current)
        locate.isEnabled = current != nil
        star.isEnabled = current != nil
        let pinned = pins.contains { $0.target == current }
        let title = pinned ? "바로가기에서 해제" : "바로가기에 추가"
        if title != star.toolTip {
            star.image = NSImage(systemSymbolName: pinned ? "star.fill" : "star", accessibilityDescription: nil)
            star.contentTintColor = pinned ? .controlAccentColor : .secondaryLabelColor
            star.toolTip = title
            star.setAccessibilityLabel(title)
        }
        updateVisibility()
    }

    private func updateVisibility() {
        tree.isHidden = !treeHeader.expanded
        scroll.isHidden = !pinHeader.expanded || list.items.isEmpty
        hint.isHidden = !pinHeader.expanded || !list.items.isEmpty
        needsLayout = true
    }

    func setOpen(_ header: ExplorerHeader, _ open: Bool) {
        guard header.expanded != open else { return }
        let workspace = header === treeHeader
        let body: NSView = workspace ? tree : scroll
        if !open, let focus = window?.firstResponder as? NSView, focus.isDescendant(of: body) {
            window?.makeFirstResponder(header)
        }
        header.expanded = open
        if !workspace { hasPinState = true }
        defaults.set(workspace ? !open : open, forKey: workspace ? Key.treeClosed : Key.pinsOpen)
        updateVisibility()
    }

    private func clampedHeight(_ value: CGFloat) -> CGFloat {
        let minimum = min(row, floor(available / 2))
        return min(max(value.rounded(), minimum), available - minimum)
    }

    override func layout() {
        super.layout()
        let both = treeHeader.expanded && pinHeader.expanded
        let pins = both ? clampedHeight(resizing ?? pinHeight) : (pinHeader.expanded ? available : 0)
        let files = treeHeader.expanded ? available - pins : 0
        let boundary = row + (pinHeader.isFirst ? pins : files)
        let treeY = treeHeader.isFirst ? 0 : boundary + 1
        let pinY = pinHeader.isFirst ? 0 : boundary + 1
        let width = bounds.width

        var x = width
        for button in [refresh, shares, locate] where !button.isHidden {
            x -= 20
            button.frame = NSRect(x: x, y: treeY, width: 20, height: row)
        }
        treeHeader.frame = NSRect(x: 0, y: treeY, width: max(0, x), height: row)
        star.frame = NSRect(x: width - 20, y: pinY, width: 20, height: row)
        pinHeader.frame = NSRect(x: 0, y: pinY, width: max(0, width - 20), height: row)
        // Do not resize a hidden document view to zero. Its scroll position must survive folding.
        if !tree.isHidden { tree.frame = NSRect(x: 0, y: treeY + row, width: width, height: files) }
        if !scroll.isHidden {
            let oldWidth = scroll.bounds.width
            scroll.frame = NSRect(x: 0, y: pinY + row, width: width, height: pins)
            if oldWidth != width { list.sizeLastColumnToFit() }
        }
        if !hint.isHidden {
            hint.frame = NSRect(x: SidebarLayout.leading, y: pinY + row, width: max(0, width - 30),
                                height: min(row, pins))
        }
        separator.frame = NSRect(x: 0, y: boundary, width: width, height: 1)
        separator.isHidden = canResize
        divider.isHidden = !canResize
        if canResize {
            divider.frame = NSRect(x: 0, y: boundary - 3, width: width, height: 7)
            divider.setAccessibilityValue(((boundary - row) * 100 / available).rounded())
        }
    }

    private func resize(to windowY: CGFloat?) {
        if let windowY, canResize {
            let y = convert(NSPoint(x: 0, y: windowY), from: nil).y - row - 0.5
            let next = clampedHeight(pinHeader.isFirst ? y : available - y)
            guard resizing != next else { return }
            resizing = next
        } else {
            resizing = nil
        }
        needsLayout = true
    }

    private func finishResize() {
        guard let resizing else { return }
        self.resizing = nil
        guard canResize else { return }
        pinHeight = clampedHeight(resizing)
        defaults.set(Double(pinHeight), forKey: Key.pinHeight)
        needsLayout = true
    }

    private func drag(_ header: ExplorerHeader, to windowPoint: NSPoint?, commit: Bool) {
        let other = header === treeHeader ? pinHeader : treeHeader
        let bottom = other.expanded ? (other.isFirst ? separator.frame.minY : bounds.maxY) : other.frame.maxY
        let target = NSRect(x: 0, y: other.frame.minY, width: bounds.width, height: bottom - other.frame.minY)
        guard let windowPoint else { preview.isHidden = true; return }
        let point = convert(windowPoint, from: nil)
        guard target.contains(point), point.y < other.frame.maxY || (point.y >= target.midY) == header.isFirst
        else {
            preview.isHidden = true
            return
        }
        if commit { swap(); return }
        let edge: CGRectEdge = header.isFirst ? .maxYEdge : .minYEdge
        let rect = target.divided(atDistance: ceil(target.height / 2), from: edge).slice
        if preview.frame != rect { preview.frame = rect }
        if preview.isHidden { preview.isHidden = false }
    }

    private func swap() {
        preview.isHidden = true
        pinHeader.isFirst.toggle()
        treeHeader.isFirst = !pinHeader.isFirst
        defaults.set(pinHeader.isFirst, forKey: Key.pinsFirst)
        needsLayout = true
    }
}
