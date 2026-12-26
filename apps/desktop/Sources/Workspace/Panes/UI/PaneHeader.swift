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
    private var active = false
    private var hover = false
    var canFloat = true
    private var floating = false
    private var buttons: [PaneButton] = []
    private var origin: CGPoint?
    private var originalFrame: CGRect?
    private var cancelMonitor: Any?
    private var tabDrag: PaneTabDrag?
    private var magnification: CGFloat = 0
    override var isFlipped: Bool { true }

    init(_ id: UUID, in host: WorkspacePaneView, tab: Bool) {
        self.id = id
        self.host = host
        isTab = tab
        super.init(frame: .zero)
        addSubview(title)
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        title.setAccessibilityElement(false)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
        func button(_ symbol: String, _ label: String, _ action: PaneAction) {
            let view = PaneButton(symbol, label) { [weak host] in host?.owner?.performPaneAction(action) }
            buttons.append(view)
            addSubview(view)
        }
        if tab {
            button("xmark", "탭 닫기", .closeTab(id))
        } else {
            button("xmark", "패널 닫기", .close(id))
            button("arrow.up.left.and.arrow.down.right", "확대", .zoom(id))
            button("macwindow.on.rectangle", "패널 띄우기", .toggleFloat(id))
            button("rectangle.split.1x2", "아래로 분할", .split(id, .down))
            button("rectangle.split.2x1", "오른쪽으로 분할", .split(id, .right))
            button("minus", "최소화", .minimize(id))
        }
    }

    required init?(coder: NSCoder) { nil }

    func show(_ name: String, active: Bool, floating: Bool = false, zoomed: Bool = false) {
        self.active = active
        self.floating = floating && !zoomed
        if !isTab {
            if zoomed { buttons[1].show("arrow.down.right.and.arrow.up.left", "확대 해제") }
            else { buttons[1].show("arrow.up.left.and.arrow.down.right", "확대") }
            if floating { buttons[2].show("rectangle.inset.filled", "다시 붙이기") }
            else { buttons[2].show("macwindow.on.rectangle", "패널 띄우기") }
        }
        title.stringValue = name
        title.textColor = active ? .labelColor : .secondaryLabelColor
        title.font = .systemFont(ofSize: isTab ? 12 : 11.5, weight: active ? .semibold : .medium)
        toolTip = name
        setAccessibilityLabel((isTab ? "탭 " : "패널 ") + name)
        setAccessibilitySelected(active)
        needsDisplay = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard !isHidden, bounds.height > 2 else { return }
        var right = bounds.width - 4
        for (index, button) in buttons.enumerated() {
            let available = (index != 5 || floating) && (index != 2 || canFloat)
            button.isHidden = !(active || hover) || !available || right < 85
            if button.isHidden { continue }
            right -= 23
            button.frame = CGRect(x: right, y: 1, width: 23, height: bounds.height - 2)
        }
        title.frame = CGRect(x: 10, y: (bounds.height - 16) / 2, width: max(0, right - 14), height: 17)
    }

    override func draw(_ dirtyRect: NSRect) {
        if active || hover {
            (active ? NSColor.controlBackgroundColor : NSColor.quaternaryLabelColor).setFill()
            bounds.fill()
        }
        if isTab {
            NSColor.separatorColor.setFill()
            CGRect(x: bounds.width - 1, y: 6, width: 1, height: bounds.height - 12).fill()
        }
        let thickness: CGFloat = active ? 2 : 1
        (active ? NSColor.controlAccentColor : NSColor.separatorColor).setFill()
        CGRect(x: 0, y: bounds.height - thickness, width: bounds.width, height: thickness).fill()
    }

    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    private func setHover(_ value: Bool) {
        hover = value
        needsDisplay = true
        needsLayout = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === title ? self : view
    }

    override func accessibilityPerformPress() -> Bool {
        guard let owner = host?.owner else { return false }
        owner.performPaneAction(isTab ? .selectTab(id) : .activate(id))
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        isTab ? nil : host?.moveMenu(id)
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
        originalFrame = host?.tiles[id]?.frame
    }

    override func mouseUp(with event: NSEvent) {
        guard origin != nil, let host else { return }
        if let tabDrag {
            cancelMove()
            tabDrag.finish(self, at: event.locationInWindow)
            return
        }
        if cancelMonitor != nil {
            let drop = floating ? nil : host.headerDrop(self, at: event.locationInWindow)
            cancelMove()
            if let drop { host.owner?.performPaneAction(drop.action) }
            return
        }
        origin = nil
        if event.clickCount == 2 && !isTab { host.owner?.performPaneAction(.zoom(id)) }
        else { _ = accessibilityPerformPress() }
    }

    // Crossing a text view cannot steal the drag or start a text insertion session.
    override func mouseDragged(with event: NSEvent) {
        guard let origin, let host else { return }
        let dx = event.locationInWindow.x - origin.x
        let dy = origin.y - event.locationInWindow.y
        if cancelMonitor == nil {
            guard hypot(dx, dy) >= 4 else { return }
            if isTab { tabDrag = PaneTabDrag() }
            if floating { host.owner?.performPaneAction(.activate(id)) }
            cancelMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.keyCode == 53 else { return event }
                if floating, let originalFrame { self.host?.setFloating(id, originalFrame) }
                cancelMove()
                return nil
            }
            alphaValue = 0.65
        }
        NSCursor.closedHand.set()
        if let tabDrag {
            tabDrag.update(self, at: event.locationInWindow)
        } else if floating, let originalFrame {
            host.setFloating(id, originalFrame.offsetBy(dx: dx, dy: dy))
        } else {
            host.preview.frame = host.bounds
            host.preview.drop = host.headerDrop(self, at: event.locationInWindow)
        }
    }

    private func cancelMove() {
        origin = nil
        guard let cancelMonitor else { return }
        NSEvent.removeMonitor(cancelMonitor)
        self.cancelMonitor = nil
        tabDrag?.clear()
        tabDrag = nil
        host?.preview.drop = nil
        alphaValue = 1
        NSCursor.arrow.set()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { cancelMove() }
        super.viewWillMove(toWindow: newWindow)
    }
}
