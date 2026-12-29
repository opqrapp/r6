import AppKit

final class PaneDividerView: NSView {
    private weak var host: WorkspacePaneView?
    private var divider: PaneDivider
    private var delta: CGFloat = 0
    private var hover = false

    init(_ divider: PaneDivider, in host: WorkspacePaneView) {
        self.divider = divider
        self.host = host
        super.init(frame: divider.frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
        setAccessibilityLabel(divider.vertical ? "좌우 패널 너비" : "상하 패널 높이")
        setAccessibilityOrientation(divider.vertical ? .vertical : .horizontal)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    func show(_ divider: PaneDivider) {
        self.divider = divider
        frame = divider.frame
        setAccessibilityValue(Int((divider.ratio * 100).rounded()))
        setAccessibilityValueDescription("\(Int((divider.ratio * 100).rounded()))%")
    }

    override func draw(_ dirtyRect: NSRect) {
        let size: CGFloat = hover ? 3 : 1
        let dx = divider.vertical ? (bounds.width - size) / 2 : 0
        let dy = divider.vertical ? 0 : (bounds.height - size) / 2
        (hover ? NSColor.controlAccentColor : NSColor.padoSeparator).setFill()
        bounds.insetBy(dx: dx, dy: dy).fill()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: divider.vertical ? .resizeLeftRight : .resizeUpDown)
    }

    override func mouseEntered(with event: NSEvent) {
        hover = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hover = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard let host else { return }
        let point = host.convert(event.locationInWindow, from: nil)
        delta = divider.vertical ? frame.midX - point.x : frame.midY - point.y
    }

    override func mouseDragged(with event: NSEvent) {
        guard let host else { return }
        var point = host.convert(event.locationInWindow, from: nil)
        if divider.vertical { point.x += delta }
        else { point.y += delta }
        host.resize(divider, at: point)
    }

    override func accessibilityPerformIncrement() -> Bool { host?.adjust(divider, by: 16) ?? false }
    override func accessibilityPerformDecrement() -> Bool { host?.adjust(divider, by: -16) ?? false }
}

extension WorkspacePaneView {
    @discardableResult
    func resize(_ divider: PaneDivider, at point: CGPoint) -> Bool {
        guard let owner, owner.paneLayout.resize(divider.id, at: point, in: paneBounds) else { return false }
        positionPanes()
        return true
    }

    @discardableResult
    func adjust(_ divider: PaneDivider, by delta: CGFloat) -> Bool {
        var point = CGPoint(x: divider.frame.midX, y: divider.frame.midY)
        if divider.vertical { point.x += delta }
        else { point.y += delta }
        return resize(divider, at: point)
    }

    func divider(for direction: PaneDirection) -> PaneDivider? {
        guard let layout = owner?.paneLayout, let pane = layout.activePane, let tile = tiles[pane] else { return nil }
        let contacts = tile.frame.insetBy(dx: -1, dy: -1)
        let lines = layout.geometry(in: paneBounds).dividers
        return lines.last { $0.vertical == direction.verticalDivider && $0.frame.intersects(contacts) }
    }

    func adjustSize(_ direction: PaneDirection) {
        if let line = divider(for: direction) { adjust(line, by: direction.before ? -24 : 24) }
    }
}
