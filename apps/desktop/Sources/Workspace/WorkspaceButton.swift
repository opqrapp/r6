import AppKit

class WorkspaceButton: NSButton {
    convenience init(_ title: String, target: AnyObject? = nil, action: Selector? = nil) {
        self.init(title: title, target: target, action: action)
        font = .r6Font()
    }

    override var isEnabled: Bool {
        didSet {
            if isEnabled != oldValue { window?.invalidateCursorRects(for: self) }
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled { addCursorRect(visibleRect, cursor: .pointingHand) }
    }
}

final class WorkspacePrimaryButton: WorkspaceButton {
    override var intrinsicContentSize: NSSize { NSSize(width: 68, height: 28) }

    override func draw(_ dirtyRect: NSRect) {
        let blue = NSColor(srgbRed: 0.05, green: 0.43, blue: 0.9, alpha: isEnabled ? 1 : 0.5)
        (isHighlighted ? blue.shadow(withLevel: 0.2) ?? blue : blue).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: font ?? NSFont.r6Font(),
                                                        .foregroundColor: NSColor.white]
        let size = title.size(withAttributes: attributes)
        title.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                   withAttributes: attributes)
    }
}
