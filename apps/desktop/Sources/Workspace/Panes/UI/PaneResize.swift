import AppKit

final class PaneDividerView: NSView {
    private weak var host: WorkspacePaneView?
    private var divider: PaneDivider
    private var delta: CGFloat = 0
    private var hover = false
    override var tag: Int { 1 }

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
        (hover ? NSColor.controlAccentColor : NSColor.separatorColor).setFill()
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

final class PaneGrip: NSView {
    private let id: UUID
    private weak var host: WorkspacePaneView?
    private var anchor = CGPoint.zero
    private var start = CGRect.zero

    init(_ id: UUID, in host: WorkspacePaneView) {
        self.id = id
        self.host = host
        super.init(frame: .zero)
        toolTip = "패널 크기 조절"
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.secondaryLabelColor.setStroke()
        for n in [5.0, 9.0] {
            NSBezierPath.strokeLine(from: CGPoint(x: bounds.maxX - n, y: 2), to: CGPoint(x: bounds.maxX - 2, y: n))
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        guard let host, let frame = host.tiles[id]?.frame else { return }
        host.owner?.performPaneAction(.activate(id))
        anchor = host.convert(event.locationInWindow, from: nil)
        start = frame
    }

    override func mouseDragged(with event: NSEvent) {
        guard let host else { return }
        let point = host.convert(event.locationInWindow, from: nil)
        var frame = start
        frame.size.width += point.x - anchor.x
        frame.size.height += point.y - anchor.y
        host.resizeFloating(id, frame)
    }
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

    func setFloating(_ id: UUID, _ frame: CGRect) {
        guard let owner, owner.paneLayout.setFloatingFrame(id, frame: frame, in: paneBounds) else { return }
        positionPanes()
    }

    func resizeFloating(_ id: UUID, _ frame: CGRect) {
        var next = frame
        next.size.width = min(paneBounds.maxX - frame.minX, max(PaneLayout.minimumSize.width, frame.width))
        next.size.height = min(paneBounds.maxY - frame.minY, max(PaneLayout.minimumSize.height, frame.height))
        setFloating(id, next)
    }

    func moveFloating(_ direction: PaneDirection) -> Bool {
        guard let tab = owner?.paneLayout.activeTab, let rect = tab.floating[tab.active] else { return false }
        let step: CGFloat = direction.before ? -24 : 24
        setFloating(tab.active, rect.offsetBy(dx: direction.verticalDivider ? step : 0,
                                             dy: direction.verticalDivider ? 0 : step))
        return true
    }

    func adjustSize(_ direction: PaneDirection) {
        guard let tab = owner?.paneLayout.activeTab, let tile = tiles[tab.active] else { return }
        let step: CGFloat = direction.before ? -24 : 24
        var rect = tile.frame
        if tab.floating[tab.active] != nil {
            if direction.verticalDivider { rect.size.width += step }
            else { rect.size.height += step }
            resizeFloating(tab.active, rect)
            return
        }
        let contacts = rect.insetBy(dx: -1, dy: -1)
        let lines = tab.geometry(in: paneBounds).dividers
        if let divider = lines.last(where: { $0.vertical == direction.verticalDivider && $0.frame.intersects(contacts) }) {
            adjust(divider, by: step)
        }
    }
}
