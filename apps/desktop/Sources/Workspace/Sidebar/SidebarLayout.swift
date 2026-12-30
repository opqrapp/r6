import AppKit

enum SidebarLayout {
    static let disclosureX: CGFloat = 13
    static let leading: CGFloat = 25
    static let indent: CGFloat = 10
    static let rowHeight: CGFloat = 22
    static let iconSize: CGFloat = 15
    static let labelOffset: CGFloat = 20

    @MainActor static func popoverEdge(for anchor: NSView) -> NSRectEdge {
        guard let root = anchor.window?.contentView else { return .minX }
        let frame = anchor.convert(anchor.bounds, to: root)
        return frame.midX < root.bounds.midX ? .maxX : .minX
    }
}

final class SidebarRowView: NSTableRowView {
    static let key = NSUserInterfaceItemIdentifier("SidebarRowView")
    weak var tree: SidebarOutline?
    private var hovered = false
    var current = false {
        didSet { if current != oldValue { needsDisplay = true } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.inVisibleRect, .mouseEnteredAndExited,
                                                             .activeInKeyWindow], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func prepareForReuse() {
        super.prepareForReuse()
        hovered = false
        current = false
    }

    override var isSelected: Bool {
        didSet { if isSelected != oldValue { updateHighlight() } }
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        updateHighlight()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        updateHighlight()
    }

    // AppKit sets selection before installing the cell. didAdd refreshes it once attached.
    var sidebarCell: SidebarCell? { numberOfColumns > 0 ? view(atColumn: 0) as? SidebarCell : nil }

    func updateHighlight() {
        let focused = isSelected && tree?.hasFocus == true
        if numberOfColumns > 0 {
            let cell = view(atColumn: 0)
            (cell as? SidebarCell)?.showActions(hovered || focused)
            (cell as? NavigationCell)?.showActions(hovered)
        }
        needsDisplay = true
    }

    private var highlight: NSBezierPath {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 5, yRadius: 5)
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        if current || hovered {
            (current ? NSColor.padoSelection : NSColor.padoInk.withAlphaComponent(0.06)).setFill()
            highlight.fill()
        }
        guard let tree, tree.showsGuides, let cell = sidebarCell else { return }
        let start = SidebarLayout.disclosureX
        let step = SidebarLayout.indent
        let left = start + max(0, floor((dirtyRect.minX - start) / step)) * step
        let end = min(dirtyRect.maxX, cell.frame.minX - SidebarLayout.leading + start)
        NSColor.padoSeparator.setFill()
        for x in stride(from: left, to: end, by: step) {
            NSRect(x: x, y: 0, width: 1, height: bounds.height).fill()
        }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        // The open document keeps the sole solid background. Selection is the keyboard target.
        let focus = tree?.hasFocus ?? isEmphasized
        guard focus || (tree != nil && !current) else { return }
        (focus ? NSColor.controlAccentColor : .tertiaryLabelColor).setStroke()
        highlight.stroke()
    }
}
