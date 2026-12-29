import AppKit

extension SidebarMode {
    var sidebarSymbol: String {
        switch self {
        case .pins: "folder"
        case .favorites: "star"
        case .search: "magnifyingglass"
        case .organizations: "building.2"
        case .comments: "tray"
        case .settings: "gearshape"
        }
    }
}

/// Icon and header gestures share the same targets. Crossing a text view never starts a paste.
final class SidebarButton: WorkspaceButton {
    let mode: SidebarMode
    weak var owner: WorkspaceWindow?
    private let header: Bool
    private var hovered = false
    private var origin: CGPoint?
    private var cancelMonitor: Any?
    private var preview: SidebarDropPreview?

    init(_ mode: SidebarMode, header: Bool = false) {
        self.mode = mode
        self.header = header
        super.init(frame: CGRect(x: 0, y: 0, width: 30, height: 28))
        isBordered = false
        target = self
        action = #selector(press)
        if header {
            title = mode.sidebarTitle
            font = .r6Font(ofSize: 12, weight: .semibold)
            alignment = .left
            imagePosition = .imageLeading
            symbolConfiguration = .init(pointSize: 12, weight: .medium)
            contentTintColor = .padoSecondary
            toolTip = title + " · 드래그해서 이동"
        } else {
            // The .toggle cell overrides the idle symbol tint when its state is off.
            setButtonType(.onOff)
            imagePosition = .imageOnly
            symbolConfiguration = WorkspaceStatusButton.iconConfiguration
            let options: NSTrackingArea.Options = [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited]
            addTrackingArea(NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil))
            updateShortcut()
            NotificationCenter.default.addObserver(self, selector: #selector(updateShortcut),
                                                   name: DesktopCommandCenter.didChange, object: DesktopCommandCenter.shared)
        }
        image = NSImage(systemSymbolName: mode.sidebarSymbol, accessibilityDescription: nil)
        setAccessibilityLabel(header ? mode.sidebarTitle : toolTip)
        setAccessibilityHelp("위치를 바꾸려면 드래그하거나 ⌥↓로 메뉴를 여세요.")
    }

    required init?(coder: NSCoder) { nil }

    @objc private func updateShortcut() {
        toolTip = switch mode {
        case .search: FindCommands.open.current.toolTip
        case .comments: DesktopCommand.inbox.current.toolTip
        case .settings: DesktopCommand.settings.current.toolTip
        default: mode.sidebarTitle
        }
        setAccessibilityLabel(toolTip)
    }

    func showSelection(_ selected: Bool) {
        assert(!header)
        state = selected ? .on : .off
        updateTint()
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        updateTint()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        updateTint()
    }

    private func updateTint() {
        guard !header else { return }
        if hovered || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            contentTintColor = .labelColor
        } else {
            contentTintColor = state == .on ? .secondaryLabelColor : .tertiaryLabelColor
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func draw(_ dirtyRect: NSRect) {
        if !header && state == .on {
            NSColor.secondaryLabelColor.setFill()
            let y = isFlipped ? bounds.maxY - 3 : bounds.minY + 2
            NSRect(x: bounds.midX - 6, y: y, width: 12, height: 1).fill()
        }
        super.draw(dirtyRect)
    }

    @objc private func press() {
        if header { owner?.dock.focus(mode) }
        else { owner?.selectPanel(mode) }
    }

    override func resetCursorRects() {
        guard isEnabled else { return }
        let area = bounds.intersection(visibleRect)
        if !area.isEmpty { addCursorRect(area, cursor: header ? .openHand : .pointingHand) }
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool {
        NSApp.currentEvent?.type != .leftMouseDown && super.acceptsFirstResponder
    }

    override func mouseDown(with event: NSEvent) {
        cancel()
        guard isEnabled else { return }
        origin = event.locationInWindow
        isHighlighted = true
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(cancel), name: name, object: window)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin, let root = window?.contentView, let owner, isEnabled else { cancel(); return }
        let point = event.locationInWindow
        if preview == nil {
            guard hypot(point.x - origin.x, point.y - origin.y) >= 4 else { return }
            let view = SidebarDropPreview(mode)
            root.addSubview(view)
            preview = view
            isHighlighted = false
            alphaValue = 0.55
            cancelMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] key in
                guard let self, key.keyCode == 53,
                      (window?.firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return key }
                cancel()
                return nil
            }
        }
        preview?.update(owner, at: point)
        (preview?.placement == nil ? NSCursor.operationNotAllowed : NSCursor.closedHand).set()
    }

    override func mouseUp(with event: NSEvent) {
        guard origin != nil, let owner, isEnabled else { cancel(); return }
        if let preview {
            preview.update(owner, at: event.locationInWindow)
            let target = preview.placement
            cancel()
            if let target { owner.movePanel(mode, to: target) }
        } else {
            cancel()
            if bounds.contains(convert(event.locationInWindow, from: nil)) { performClick(nil) }
        }
    }

    @objc private func cancel() {
        guard origin != nil else { return }
        origin = nil
        isHighlighted = false
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        center.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
        guard let preview else { return }
        preview.removeFromSuperview()
        self.preview = nil
        if let cancelMonitor { NSEvent.removeMonitor(cancelMonitor) }
        cancelMonitor = nil
        alphaValue = 1
        NSCursor.arrow.set()
    }

    override func viewDidHide() {
        cancel()
        super.viewDidHide()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { cancel() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func menu(for event: NSEvent) -> NSMenu? { moveMenu() }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .option,
           event.keyCode == 125, accessibilityPerformShowMenu() { return }
        super.keyDown(with: event)
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let menu = moveMenu() else { return false }
        return menu.popUp(positioning: nil, at: CGPoint(x: 0, y: bounds.midY), in: self)
    }

    private func moveMenu() -> NSMenu? {
        guard let owner, isEnabled else { return nil }
        let menu = NSMenu.r6Menu()
        if owner.isPanelVisible(mode), owner.sidebarLayout.canRestore(owner.sidebarLayout.side(of: mode)) {
            menu.addItem(withTitle: "이전 분할로 돌아가기", action: #selector(restoreSplit), keyEquivalent: "").target = self
        }
        func add(_ title: String, _ placement: SidebarPlacement) {
            guard owner.canPlacePanel(mode, at: placement) else { return }
            let item = menu.addItem(withTitle: title, action: #selector(move(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = placement
        }
        for side in SidebarSide.allCases {
            add(side.sidebarTitle + " 전체 높이로 열기", .full(side))
            for other in owner.sidebarModes(side) where other != mode {
                add(other.sidebarTitle + " 위에 놓기", .split(other, above: true))
                add(other.sidebarTitle + " 아래에 놓기", .split(other, above: false))
            }
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        for side in SidebarSide.allCases {
            let icons = owner.sidebarLayout.icons(side)
            guard let index = icons.firstIndex(of: mode) else {
                add("아이콘을 " + side.sidebarTitle + "으로 이동", .icons(side, index: icons.count))
                continue
            }
            if index > icons.startIndex {
                add("아이콘 한 칸 왼쪽으로", .icons(side, index: index - 1))
            }
            if index + 1 < icons.endIndex {
                add("아이콘 한 칸 오른쪽으로", .icons(side, index: index + 1))
            }
        }
        return menu
    }

    @objc private func restoreSplit() {
        guard let owner, owner.isPanelVisible(mode) else { return }
        owner.restorePanels(owner.sidebarLayout.side(of: mode))
    }

    @objc private func move(_ item: NSMenuItem) {
        guard let owner, isEnabled, let target = item.representedObject as? SidebarPlacement,
              owner.canPlacePanel(mode, at: target) else { return }
        owner.movePanel(mode, to: target)
    }
}
