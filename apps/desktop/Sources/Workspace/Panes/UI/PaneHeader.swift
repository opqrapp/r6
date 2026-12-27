import AppKit

final class PaneButton: WorkspaceButton {
    var onPress: (@MainActor () -> Void)?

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
    private(set) var singlePane = false
    private var active = false
    private var hover = false
    private var tabDescription = ""
    private var tabStatus = PaneTabStatus.normal
    private var buttons: [PaneButton] = []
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
        super.init(frame: .zero)
        if let breadcrumb { addSubview(breadcrumb) }
        else { addSubview(title) }
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        title.setAccessibilityElement(false)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        func button(_ symbol: String, _ label: String, _ action: PaneAction) {
            let view = PaneButton(symbol, label) { [weak host] in host?.owner?.performPaneAction(action) }
            buttons.append(view)
            addSubview(view)
        }
        if tab {
            let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]
            addTrackingArea(NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil))
            clipsToBounds = true
            button("xmark", "탭 닫기", .closeTab(id))
        } else {
            button("rectangle.split.2x1", "오른쪽으로 분할", .split(id, .right))
            button("rectangle.split.1x2", "아래로 분할", .split(id, .down))
            button("arrow.up.left.and.arrow.down.right", "확대", .zoom(id))
            button("xmark", "패널 닫기", .close(id))
        }
    }

    required init?(coder: NSCoder) { nil }

    func showTab(_ tab: PaneTab, in owner: WorkspaceWindow, duplicates: Set<String> = []) {
        assert(isTab && tab.id == id)
        let label = PaneTabLabel(tab.active, in: owner, duplicates: duplicates)
        let panelCount = tab.panes.count
        let preview = owner.paneLayout.previewTabID == id
        tabDescription = label.path + (panelCount > 1 ? " · 패널 \(panelCount)개" : "")
        if preview { tabDescription += " · 임시 탭" }
        title.lineBreakMode = label.lineBreak
        active = owner.paneLayout.activeTab?.id == id
        title.textColor = active ? .labelColor : .secondaryLabelColor
        let font = NSFont.r6Font(ofSize: 13, weight: active ? .semibold : .regular)
        // The system italic face leaves Hangul fallback glyphs upright.
        var slant = CGAffineTransform(a: 1, b: 0, c: 0.22, d: 1, tx: 0, ty: 0)
        title.font = preview ? CTFontCreateCopyWithAttributes(font, 0, &slant, nil) : font
        title.stringValue = label.title
        setAccessibilitySelected(active)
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

    func showPane(active: Bool, singlePane: Bool, zoomed: Bool) {
        assert(!isTab)
        self.active = active
        self.singlePane = singlePane
        let zoom = buttons[2]
        zoom.isEnabled = !singlePane || zoomed
        if zoomed { zoom.show("arrow.down.right.and.arrow.up.left", "확대 해제") }
        else { zoom.show("arrow.up.left.and.arrow.down.right", "확대") }
        setAccessibilitySelected(active)
        needsDisplay = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard !isHidden, bounds.height > 2 else { return }
        if isTab {
            let frame = PaneTabFrame(bounds: bounds)
            buttons[0].isHidden = !(active || hover) || bounds.width < 85
            buttons[0].frame = frame.close
            title.frame = frame.title
            return
        }
        var right = bounds.maxX - 4
        for button in buttons.reversed() {
            right -= 23
            button.frame = CGRect(x: right, y: 1, width: 23, height: bounds.height - 2)
        }
        breadcrumb?.frame = CGRect(x: 5, y: 0, width: max(0, right - 9), height: bounds.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isTab {
            PaneTabFrame(bounds: bounds).draw(active: active, hover: hover, status: tabStatus)
            return
        }
        let highlight = active && !singlePane
        let height: CGFloat = highlight ? 2 : 1
        (highlight ? NSColor.systemBlue : NSColor.separatorColor).setFill()
        CGRect(x: 0, y: bounds.height - height, width: bounds.width, height: height).fill()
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
        return view === title || view === breadcrumb ? self : view
    }

    // The strip overlaps the native title bar. Only its empty space should move the window.
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { isTab }

    override func accessibilityPerformPress() -> Bool {
        guard let owner = host?.owner else { return false }
        owner.performPaneAction(isTab ? .selectTab(id) : .activate(id))
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard isTab else { return host?.moveMenu(id) }
        guard let host, let owner = host.owner,
              let tab = owner.paneLayout.tabs.first(where: { $0.id == id }) else { return nil }
        if owner.paneLayout.activeTab?.id != id { owner.performPaneAction(.selectTab(id)) }
        guard owner.paneLayout.activePane == tab.active else { return nil }
        let menu = tab.panes.count == 1 ? host.moveMenu(tab.active) : NSMenu.r6Menu()
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addTabWindowCommand(for: owner)
        return menu
    }

    override func magnify(with event: NSEvent) {
        guard !isTab, let owner = host?.owner, let tab = owner.paneLayout.activeTab else {
            super.magnify(with: event)
            return
        }
        if event.phase.contains(.began) { magnification = 0 }
        guard !event.phase.contains(.cancelled) else { return }
        magnification += event.magnification
        if (magnification > 0.2 && tab.zoomed != id) || (magnification < -0.2 && tab.zoomed == id) {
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
        host?.tabBar.preview.drop = nil
        alphaValue = 1
        NSCursor.arrow.set()
    }

    override func viewDidHide() {
        cancelMove()
        super.viewDidHide()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { cancelMove() }
        super.viewWillMove(toWindow: newWindow)
    }
}
