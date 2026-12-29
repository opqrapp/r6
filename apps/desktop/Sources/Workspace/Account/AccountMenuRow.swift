import AppKit

/// A full-width button with an optional second line, shortcut or check mark.
final class AccountMenuRow: WorkspaceButton {
    private let badge: AccountBadge?
    var photo: NSImage? { didSet { needsDisplay = true } }
    private let hint: String
    private let perform: () -> Void
    private var hovered = false

    init(_ title: String, symbol: String, hint: String = "", badge: AccountBadge? = nil,
         action: @escaping () -> Void) {
        self.badge = badge
        self.hint = hint
        self.perform = action
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        font = .r6Font(ofSize: 13)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [.padoSecondary]))
        target = self
        self.action = #selector(activate)
        setAccessibilityLabel([title, badge?.person.email, hint].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: " · "))
        if let badge {
            toolTip = title + " · " + badge.person.email
            setAccessibilityHelp("내 프로필 편집")
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow,
            .mouseEnteredAndExited], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { isEnabled }
    override var isFlipped: Bool { true }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

    @objc private func activate() { perform() }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76, 49: performClick(nil)
        default: super.keyDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovered || isHighlighted {
            NSColor.padoInk.withAlphaComponent(isHighlighted ? 0.14 : 0.07).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        }
        let text = NSColor.padoInk
        let secondary = NSColor.padoSecondary
        func label(_ value: String, x: CGFloat, y: CGFloat, width: CGFloat, font: NSFont, color: NSColor) {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: color, .paragraphStyle: style
            ]
            let height = ceil(value.size(withAttributes: attributes).height)
            value.draw(in: NSRect(x: x, y: y - height / 2, width: width, height: height), withAttributes: attributes)
        }
        let y = bounds.midY
        let iconX: CGFloat = badge == nil ? 11 : bounds.width - 26
        if let image {
            let scale = 16 / max(1, image.size.width, image.size.height)
            let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            let rect = NSRect(x: iconX + 8 - size.width / 2, y: y - size.height / 2,
                              width: size.width, height: size.height)
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if let badge {
            badge.draw(in: NSRect(x: 9, y: y - 19, width: 38, height: 38), photo: photo)
            label(title, x: 57, y: y - 9, width: iconX - 62, font: .r6Font(ofSize: 14, weight: .semibold), color: text)
            label(badge.person.email, x: 57, y: y + 10, width: iconX - 62, font: .r6Font(ofSize: 12), color: secondary)
        } else {
            let size = NSFont.r6Font(ofSize: 12)
            let width = ceil(hint.size(withAttributes: [.font: size]).width)
            label(title, x: 37, y: y, width: bounds.width - 51 - width, font: .r6Font(ofSize: 13), color: text)
            if width > 0 {
                label(hint, x: bounds.width - 11 - width, y: y, width: width, font: size, color: secondary)
            }
        }
    }
}
