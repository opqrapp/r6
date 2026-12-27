import AppKit

enum SidebarLayout {
    static let leading: CGFloat = 16
    static let indent: CGFloat = 13
    static let rowHeight: CGFloat = 26
    static let iconSize: CGFloat = 18
    static let labelOffset: CGFloat = 24
    static let shortcutsGap: CGFloat = 12
    static let organizationGap: CGFloat = 8

    static func dividerFrame(width: CGFloat, top: CGFloat, gap: CGFloat) -> NSRect {
        NSRect(x: leading, y: top + gap / 2, width: max(0, width - 2 * leading), height: 1)
    }
}

// Full-width tables avoid AppKit's automatic padding above and below each list.
// Keep the inset selection around the content, leaving the divider outside it.
final class SidebarRowView: NSTableRowView {
    private var divider: NSBox?

    func addOrganizationDivider() {
        let line = NSBox()
        line.boxType = .separator
        line.setAccessibilityElement(false)
        addSubview(line)
        divider = line
    }

    override func layout() {
        super.layout()
        divider?.frame = SidebarLayout.dividerFrame(width: bounds.width, top: 0, gap: SidebarLayout.organizationGap)
    }

    override func drawSelection(in dirtyRect: NSRect) {
        let gap = divider == nil ? 0 : SidebarLayout.organizationGap
        let content = bounds.divided(atDistance: gap, from: .minYEdge).remainder
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(roundedRect: content.insetBy(dx: 10, dy: 0), xRadius: 8, yRadius: 8).addClip()
        super.drawSelection(in: dirtyRect)
    }
}
