import AppKit

/// The button remains a single click target, including the counter at its upper right.
final class CommentBadge: NSView {
    private var count = 0
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(_ unread: Int) {
        assert(unread >= 0)
        count = unread
        isHidden = unread == 0
        let width: CGFloat = unread > 9 ? 18 : 14
        frame.size = NSSize(width: width, height: 14)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let text = (count > 9 ? "9+" : String(count)) as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        NSColor.systemRed.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        let size = text.size(withAttributes: attributes)
        let origin = NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2)
        text.draw(at: origin, withAttributes: attributes)
    }
}
