import AppKit

/// The table and binding editor use the same glyphs and grouping as menu shortcuts.
final class ShortcutKeycaps: NSView {
    var alignment: NSTextAlignment = .left {
        didSet { needsDisplay = true }
    }

    private var shortcut: CommandShortcut?

    func show(_ shortcut: CommandShortcut?) {
        self.shortcut = shortcut
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let shortcut, bounds.width > 0, bounds.height > 0,
              let context = NSGraphicsContext.current?.cgContext else { return }
        let strokes = [shortcut.first, shortcut.second].compactMap { $0 }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.labelColor
        ]
        var caps = [(String, NSRect, NSSize)]()
        var x: CGFloat = 0
        for stroke in strokes {
            if !caps.isEmpty { x += 6 }
            for key in stroke.modifierLabel.map(String.init) + [stroke.keyLabel] {
                let size = key.size(withAttributes: attributes)
                let width = max(18, ceil(size.width) + 8)
                caps.append((key, NSRect(x: x, y: 0, width: width, height: 19), size))
                x += width + 3
            }
        }

        let width = x - 3
        let scale = min(1, bounds.width / width, bounds.height / 19)
        let start = alignment == .center ? floor((bounds.width - width * scale) / 2) : 0
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: start, y: floor((bounds.height - 19 * scale) / 2))
        context.scaleBy(x: scale, y: scale)
        for (key, rect, size) in caps {
            let cap = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
            NSColor.labelColor.withAlphaComponent(0.05).setFill()
            cap.fill()
            NSColor.labelColor.withAlphaComponent(0.22).setStroke()
            cap.stroke()
            key.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
                     withAttributes: attributes)
        }
    }
}
