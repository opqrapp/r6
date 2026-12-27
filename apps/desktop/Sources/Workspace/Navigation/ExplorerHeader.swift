import AppKit

/// A mouse gesture leaves the editor focused. Only the handle that owns it listens for Escape.
class ExplorerHandle: NSView {
    private var escapeMonitor: Any?
    private(set) var origin: NSPoint?
    private(set) var hover = false
    private(set) var focused = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]
        addTrackingArea(NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil))
        setAccessibilityElement(true)
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { NSApp.currentEvent?.type != .leftMouseDown }
    override var mouseDownCanMoveWindow: Bool { false }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        focused = true
        updateAppearance()
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        focused = false
        updateAppearance()
        return true
    }

    override func mouseEntered(with event: NSEvent) {
        hover = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        hover = false
        updateAppearance()
    }

    func updateAppearance() { needsDisplay = true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 && origin != nil {
            cancelOperation(nil)
            return
        }
        guard event.keyCode == 48, event.modifierFlags.intersection([.option, .command, .control]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        if event.modifierFlags.contains(.shift) { window?.selectPreviousKeyView(self) }
        else { window?.selectNextKeyView(self) }
    }

    override func mouseDown(with event: NSEvent) {
        if origin != nil { cancelOperation(nil) }
        origin = event.locationInWindow
        NotificationCenter.default.addObserver(self, selector: #selector(cancelOperation(_:)),
                                               name: NSWindow.didResignKeyNotification, object: window)
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53 else { return event }
            cancelOperation(nil)
            return nil
        }
    }

    func endTracking() {
        origin = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
    }

    override func viewDidHide() {
        if origin != nil { cancelOperation(nil) }
        hover = false
        updateAppearance()
        super.viewDidHide()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if origin != nil { cancelOperation(nil) }
        super.viewWillMove(toWindow: newWindow)
    }
}

final class ExplorerHeader: ExplorerHandle {
    let title: String
    var expanded = true {
        didSet { if expanded != oldValue { updateDisclosure() } }
    }
    var isFirst = true {
        didSet { if isFirst != oldValue { updateDirection() } }
    }
    var onToggle: (() -> Void)?
    var onMove: (() -> Void)? {
        didSet { updateDirection() }
    }
    var onDrag: ((NSPoint?) -> Void)?
    var onDrop: ((NSPoint) -> Void)?

    private let label: NSTextField
    private let disclosure = NSImageView()
    private let move = ExplorerHeader.makeButton()
    private var dragging = false

    init(title: String) {
        self.title = title
        label = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        label.font = .r6Font(ofSize: 12, weight: .semibold)
        label.textColor = .padoSecondary
        label.lineBreakMode = .byTruncatingTail
        label.setAccessibilityElement(false)
        disclosure.symbolConfiguration = .init(pointSize: 10, weight: .medium)
        disclosure.contentTintColor = .padoSecondary
        disclosure.setAccessibilityElement(false)
        move.target = self
        move.action = #selector(movePane)
        move.isHidden = true
        addSubview(disclosure)
        addSubview(label)
        addSubview(move)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        updateDisclosure()
    }

    required init?(coder: NSCoder) { nil }

    static func makeButton() -> WorkspaceButton {
        let button = WorkspaceButton()
        button.title = ""
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        button.contentTintColor = .padoSecondary
        button.refusesFirstResponder = true
        return button
    }

    private func updateDisclosure() {
        let symbol = expanded ? "chevron.down" : "chevron.right"
        disclosure.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        setAccessibilityExpanded(expanded)
        toolTip = title + (expanded ? " 접기" : " 펼치기")
    }

    private func updateDirection() {
        guard onMove != nil else {
            move.isHidden = true
            setAccessibilityCustomActions([])
            return
        }
        let action = isFirst ? "아래로 이동" : "위로 이동"
        move.image = NSImage(systemSymbolName: isFirst ? "arrow.down" : "arrow.up", accessibilityDescription: nil)
        move.toolTip = title + " " + action + (isFirst ? " (⌥↓)" : " (⌥↑)")
        move.setAccessibilityLabel(title + " " + action)
        setAccessibilityCustomActions([NSAccessibilityCustomAction(name: action) { [weak self] in
            guard let move = self?.onMove else { return false }
            move()
            return true
        }])
    }

    override func updateAppearance() {
        super.updateAppearance()
        move.isHidden = onMove == nil || !(hover || focused)
    }

    override func layout() {
        super.layout()
        disclosure.frame = NSRect(x: 6, y: bounds.midY - 7, width: 14, height: 14)
        move.frame = NSRect(x: bounds.maxX - 22, y: 0, width: 22, height: bounds.height)
        let end = onMove == nil ? bounds.maxX : move.frame.minX
        label.frame = NSRect(x: 24, y: bounds.midY - 8, width: max(0, end - 24), height: 16)
    }

    override func draw(_ dirtyRect: NSRect) {
        if hover {
            NSColor.padoInk.withAlphaComponent(0.05).setFill()
            bounds.fill()
        }
        if focused {
            NSColor.controlAccentColor.setStroke()
            NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === label || view === disclosure ? self : view
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(visibleRect, cursor: onMove == nil ? .pointingHand : .openHand)
    }

    @objc private func movePane() { onMove?() }
    @objc func performClick(_ sender: Any?) { onToggle?() }

    override func accessibilityPerformPress() -> Bool {
        guard let onToggle else { return false }
        onToggle()
        return true
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.option, .control, .shift, .command])
        if let onMove, flags == .option, event.keyCode == 125 || event.keyCode == 126 {
            if isFirst == (event.keyCode == 125) { onMove() }
            return
        }
        guard flags.isEmpty else { super.keyDown(with: event); return }
        switch event.keyCode {
        case 36, 49, 76: onToggle?()
        case 123, 124: if expanded != (event.keyCode == 124) { onToggle?() }
        default: super.keyDown(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin, let onDrag else { return }
        let point = event.locationInWindow
        if !dragging {
            guard hypot(point.x - origin.x, point.y - origin.y) >= 5 else { return }
            dragging = true
            alphaValue = 0.55
        }
        NSCursor.closedHand.set()
        onDrag(point)
    }

    override func mouseUp(with event: NSEvent) {
        guard origin != nil else { return }
        endTracking()
        if dragging {
            finishDrag()
            onDrop?(event.locationInWindow)
        } else if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onToggle?()
        }
    }

    override func cancelOperation(_ sender: Any?) {
        guard origin != nil else { super.cancelOperation(sender); return }
        endTracking()
        if dragging {
            finishDrag()
            onDrag?(nil)
        }
    }

    private func finishDrag() {
        dragging = false
        alphaValue = 1
        NSCursor.arrow.set()
    }
}
