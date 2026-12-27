import AppKit

/// The preview follows the pointer. Only the pointer itself determines the drop.
final class SidebarDropPreview: NSView {
    private let mode: SidebarMode
    private let overlay = SidebarDropOverlay()
    var placement: SidebarPlacement? { overlay.active }

    init(_ mode: SidebarMode) {
        self.mode = mode
        let label = NSTextField.r6Label(mode.sidebarTitle)
        label.font = .r6Font(ofSize: 12, weight: .semibold)
        label.textColor = .padoInk
        label.sizeToFit()
        let icon = NSImageView(frame: CGRect(x: 9, y: 6, width: 16, height: 16))
        icon.image = NSImage(systemSymbolName: mode.sidebarSymbol, accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        icon.contentTintColor = .padoInk
        super.init(frame: CGRect(x: 0, y: 0, width: label.frame.width + 39, height: 28))
        label.setFrameOrigin(CGPoint(x: 29, y: (bounds.midY - label.frame.height / 2).rounded()))
        for view in [icon, label] {
            view.setAccessibilityElement(false)
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if newSuperview !== superview { overlay.removeFromSuperview() }
        super.viewWillMove(toSuperview: newSuperview)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        NSColor.padoPaper.setFill()
        path.fill()
        NSColor.padoSecondary.setStroke()
        path.stroke()
    }

    func update(_ owner: WorkspaceWindow, at location: CGPoint) {
        guard let root = superview else { return }
        if overlay.superview !== root { root.addSubview(overlay, positioned: .below, relativeTo: self) }
        overlay.frame = root.bounds
        overlay.update(zones(in: owner), at: location)
        let area = root.bounds.insetBy(dx: 4, dy: 4)
        let point = root.convert(location, from: nil)
        let right = point.x + 14
        let below = point.y - 12 - bounds.height
        let x = right + bounds.width <= area.maxX ? right : point.x - 14 - bounds.width
        let y = below >= area.minY ? below : point.y + 12
        setFrameOrigin(CGPoint(x: min(max(x.rounded(), area.minX), area.maxX - bounds.width),
                               y: min(max(y.rounded(), area.minY), area.maxY - bounds.height)))
    }

    // Guides and the final hit test use exactly the same valid, non-overlapping window rectangles.
    private func zones(in owner: WorkspaceWindow) -> [SidebarDropZone] {
        var zones: [SidebarDropZone] = []
        for side in SidebarSide.allCases {
            let strip = side == .left ? owner.rail.left : owner.rail.right
            zones += strip.insertionZones(side, moving: mode)

            let frame = owner.sidebarFrame(side)
            guard !frame.isEmpty else { continue }
            let outside: CGRectEdge = side == .left ? .minXEdge : .maxXEdge
            let (edge, inner) = frame.divided(atDistance: 22, from: outside)
            zones.append(SidebarDropZone(.full(side), edge))
            for other in owner.sidebarModes(side) where other != mode {
                let panel = owner.panelFrame(other).intersection(inner)
                guard !panel.isEmpty else { continue }
                let (upper, lower) = panel.divided(atDistance: panel.height / 2, from: .maxYEdge)
                zones.append(SidebarDropZone(.split(other, above: true), upper))
                zones.append(SidebarDropZone(.split(other, above: false), lower))
            }
        }
        return zones.filter { owner.canPlacePanel(mode, at: $0.placement) }
    }
}

private extension SidebarIconStrip {
    func insertionZones(_ side: SidebarSide, moving mode: SidebarMode) -> [SidebarDropZone] {
        let strip = convert(bounds, to: nil)
        if buttons.isEmpty { return [SidebarDropZone(.icons(side, index: 0), strip)] }

        // Adjacent button midpoints define one insertion gap, independent of any panel split.
        let icons = convert(iconBounds, to: nil)
        let left = side == .left ? strip.minX : icons.minX
        let right = side == .right ? strip.maxX : icons.maxX
        let remaining = buttons.filter { $0.mode != mode }
        var zones: [SidebarDropZone] = []
        var start = left
        func add(_ index: Int, to end: CGFloat, marker: CGFloat) {
            let box = CGRect(x: start, y: icons.minY, width: end - start, height: icons.height)
            let line = min(max(marker, left + 2), right - 2)
            zones.append(SidebarDropZone(.icons(side, index: index), box, marker: line))
            start = end
        }
        for (index, button) in remaining.enumerated() {
            let icon = button.convert(button.bounds, to: nil)
            add(index, to: icon.midX, marker: icon.minX)
        }
        add(remaining.endIndex, to: right, marker: icons.maxX)
        return zones
    }
}
