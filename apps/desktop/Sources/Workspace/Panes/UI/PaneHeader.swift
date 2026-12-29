import AppKit

class PaneButton: WorkspaceButton {
    final var onPress: (@MainActor () -> Void)?

    init(_ symbol: String, _ label: String, action: @escaping @MainActor () -> Void) {
        super.init(frame: .zero)
        onPress = action
        target = self
        self.action = #selector(press)
        isBordered = false
        imagePosition = .imageOnly
        symbolConfiguration = .init(pointSize: 12, weight: .medium)
        contentTintColor = .secondaryLabelColor
        show(symbol, label)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ symbol: String, _ label: String) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        toolTip = label
        setAccessibilityLabel(label)
    }

    @objc private func press() { onPress?() }
}

final class PaneHeader: NSView {
    weak var host: WorkspacePaneView?
    let id: UUID
    let isTab: Bool
    let title = NSTextField(labelWithString: "")
    let breadcrumb: PaneBreadcrumb?
    private var avatars: PresenceAvatars? { host?.owner?.detail.presence.avatars }
    private(set) var singlePane = false
    private var selectedTab = false
    private var activePane = false
    private var hover = false
    private var tabDescription = ""
    private var tabStatus = PaneTabStatus.normal
    private let tabClose: PaneTabCloseButton?
    private var privateIcon: NSImageView?
    private var origin: CGPoint?
    private var cancelMonitor: Any?
    private var tabDrag: PaneTabDrag?
    private var magnification: CGFloat = 0
    override var isFlipped: Bool { true }

    init(_ id: UUID, in host: WorkspacePaneView, tab: Bool) {
        self.id = id
        self.host = host
        isTab = tab
        breadcrumb = tab ? nil : PaneBreadcrumb(id, in: host, current: title)
        tabClose = tab ? PaneTabCloseButton { [weak host] in
            host?.owner?.performPaneAction(.closeTab(id))
        } : nil
        super.init(frame: .zero)
        if let breadcrumb { addSubview(breadcrumb) }
        else { addSubview(title) }
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        title.setAccessibilityElement(false)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        if let tabClose {
            addSubview(tabClose)
            let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]
            addTrackingArea(NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil))
            clipsToBounds = true
        }
    }

    required init?(coder: NSCoder) { nil }

    func showTab(_ tab: PaneTab, in owner: WorkspaceWindow, duplicateTitle: String?) {
        assert(isTab && tab.id == id)
        let label = PaneTabLabel(id, in: owner, duplicateTitle: duplicateTitle)
        let group = owner.paneLayout.group(for: id)
        let preview = group?.previewTabID == id || owner.finding.tabs?.temporary == id
        tabDescription = label.path
        if let help = PrivateTabIcon.help(for: label.visibility) { tabDescription += " · " + help }
        if preview { tabDescription += " · 임시 탭" }
        let closeHelp = owner.tabCloseHelp(id)
        tabClose?.toolTip = closeHelp
        tabClose?.setAccessibilityLabel(closeHelp)
        title.lineBreakMode = label.lineBreak
        selectedTab = group?.active == id
        activePane = group?.id == owner.paneLayout.activePane
        title.textColor = selectedTab ? .padoInk : .padoSecondary
        if label.visibility == .draft, privateIcon == nil {
            let icon = NSImageView(image: PrivateTabIcon.image)
            icon.setAccessibilityElement(false)
            addSubview(icon)
            privateIcon = icon
        }
        privateIcon?.isHidden = label.visibility != .draft
        privateIcon?.contentTintColor = title.textColor
        let font = NSFont.r6Font(ofSize: 13, weight: selectedTab ? .semibold : .regular)
        // The system italic face leaves Hangul fallback glyphs upright.
        var slant = CGAffineTransform(a: 1, b: 0, c: 0.22, d: 1, tx: 0, ty: 0)
        title.font = preview ? CTFontCreateCopyWithAttributes(font, 0, &slant, nil) : font
        title.stringValue = label.title
        setAccessibilitySelected(selectedTab)
        needsDisplay = true
        needsLayout = true
        updateTabStatus(tab, in: owner)
    }

    func updateTabStatus(_ tab: PaneTab, in owner: WorkspaceWindow) {
        assert(isTab && tab.id == id)
        let status = PaneTabStatus.status(tab, in: owner)
        let description = status == .normal ? tabDescription : tabDescription + " · " + status.rawValue
        if toolTip != description {
            toolTip = description
            setAccessibilityLabel("탭 " + description)
        }
        if tabStatus != status {
            tabStatus = status
            needsDisplay = true
        }
    }

    func showPane(active: Bool, singlePane: Bool) {
        assert(!isTab)
        self.singlePane = singlePane
        // Presence follows the active editor, even when two panes show the same document.
        if active, let avatars, avatars.superview !== self { addSubview(avatars) }
        setAccessibilitySelected(active)
        needsDisplay = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard !isHidden, bounds.height > 2 else { return }
        if let tabClose {
            let frame = PaneTabFrame(bounds: bounds)
            tabClose.isHidden = !(selectedTab || hover) || bounds.width < 85
            tabClose.frame = frame.close
            var area = frame.title
            if let icon = privateIcon, !icon.isHidden {
                icon.frame = NSRect(x: area.minX, y: area.midY - 8, width: 16, height: 16)
                area = area.divided(atDistance: 18, from: .minXEdge).remainder
            }
            title.frame = area
        } else if let breadcrumb, let tile = superview as? PaneTile {
            let leading = OutlineEditor.horizontalInset
            // Match the editor's inset below the path with the same gap above it.
            let gap = OutlineEditor.workspaceVerticalInset
            var row = CGRect(x: leading, y: gap, width: max(0, bounds.width - leading - 6),
                             height: max(0, bounds.height - gap))
            if !tile.publication.isHidden {
                let width = tile.publication.width(compact: row.width < 335)
                (tile.publication.frame, row) = row.divided(atDistance: width, from: .maxXEdge)
            }
            if !tile.commentButton.isHidden {
                let width = ceil(tile.commentButton.fittingSize.width) + 12
                (tile.commentButton.frame, row) = row.divided(atDistance: width, from: .maxXEdge)
            }
            (tile.completedRows.toggle.frame, row) = row.divided(atDistance: 26, from: .maxXEdge)
            (tile.star.frame, row) = row.divided(atDistance: 26, from: .maxXEdge)
            if let avatars, avatars.superview === self, !avatars.isHidden {
                let width = avatars.sizing.width(available: row.width - breadcrumb.reservedWidth)
                (avatars.frame, row) = row.divided(atDistance: width, from: .maxXEdge)
            }
            breadcrumb.frame = row
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isTab else { return }
        PaneTabFrame(bounds: bounds).draw(selected: selectedTab, activePane: activePane,
                                         hover: hover, status: tabStatus)
    }

    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    private func setHover(_ value: Bool) {
        hover = value
        needsDisplay = true
        needsLayout = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let view = super.hitTest(point) else { return nil }
        return view === title || view === breadcrumb || view === privateIcon ? self : view
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { isTab }

    override func accessibilityPerformPress() -> Bool {
        guard let owner = host?.owner else { return false }
        owner.performPaneAction(isTab ? .selectTab(id) : .activate(id))
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard isTab else { return host?.moveMenu(id) }
        guard let host, let owner = host.owner else { return nil }
        if owner.paneLayout.activeTab?.id != id { owner.performPaneAction(.selectTab(id)) }
        guard owner.paneLayout.activeTab?.id == id, let group = owner.paneLayout.activeGroup else { return nil }
        let menu = host.tabMenu(for: group)
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addTabWindowCommand(for: owner)
        return menu
    }

    override func magnify(with event: NSEvent) {
        guard !isTab, let owner = host?.owner else {
            super.magnify(with: event)
            return
        }
        if event.phase.contains(.began) { magnification = 0 }
        guard !event.phase.contains(.cancelled) else { return }
        magnification += event.magnification
        if (magnification > 0.2 && owner.paneLayout.zoomed != id) || (magnification < -0.2 && owner.paneLayout.zoomed == id) {
            owner.performPaneAction(.zoom(id))
        }
    }

    override func mouseDown(with event: NSEvent) {
        cancelMove()
        origin = event.locationInWindow
    }

    override func mouseUp(with event: NSEvent) {
        guard origin != nil, let host else { cancelMove(); return }
        if let tabDrag {
            cancelMove()
            tabDrag.finish(self, at: event.locationInWindow)
            return
        }
        if cancelMonitor != nil {
            let drop = host.headerDrop(self, at: event.locationInWindow)
            cancelMove()
            if let drop { host.owner?.performPaneAction(drop.action) }
            return
        }
        origin = nil
        if event.clickCount != 2 { _ = accessibilityPerformPress() }
        else if isTab { host.owner?.keepTab(id) }
        else { host.owner?.performPaneAction(.zoom(id)) }
    }

    // Crossing a text view cannot steal the drag or start a text insertion session.
    override func mouseDragged(with event: NSEvent) {
        guard let origin, let host else { return }
        let dx = event.locationInWindow.x - origin.x
        let dy = origin.y - event.locationInWindow.y
        if cancelMonitor == nil {
            guard hypot(dx, dy) >= 4 else { return }
            if isTab { tabDrag = PaneTabDrag() }
            for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(cancelMove(_:)), name: name, object: window)
            }
            cancelMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.keyCode == 53 else { return event }
                cancelMove()
                return nil
            }
            alphaValue = 0.65
        }
        NSCursor.closedHand.set()
        if let tabDrag {
            tabDrag.update(self, at: event.locationInWindow)
        } else {
            host.previewHeaderDrop(self, at: event.locationInWindow)
        }
    }

    @objc private func cancelMove(_ notification: Notification? = nil) {
        origin = nil
        guard let cancelMonitor else { return }
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        center.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
        NSEvent.removeMonitor(cancelMonitor)
        self.cancelMonitor = nil
        tabDrag?.clear()
        tabDrag = nil
        host?.preview.drop = nil
        alphaValue = 1
        NSCursor.arrow.set()
    }

    override func viewDidHide() {
        cancelMove()
        if hover { setHover(false) }
        super.viewDidHide()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { cancelMove() }
        super.viewWillMove(toWindow: newWindow)
    }
}
