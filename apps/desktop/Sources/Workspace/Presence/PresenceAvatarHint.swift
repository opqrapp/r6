import AppKit

/// The same non-interactive hint follows the hovered or keyboard-focused face.
final class PresenceAvatarHint: NSView {
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.backgroundColor = NSColor(white: 0.16, alpha: 0.96).cgColor
        label.alignment = .center
        label.font = .r6Font(ofSize: 12)
        label.textColor = .white
        label.maximumNumberOfLines = 2
        label.lineBreakMode = .byTruncatingMiddle
        label.cell?.usesSingleLineMode = false
        label.setAccessibilityElement(false)
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ text: String, below button: PresenceAvatar) {
        guard let root = button.window?.contentView else { removeFromSuperview(); return }
        label.stringValue = text
        let anchor = root.convert(button.bounds, from: button)
        let limit = min(400, root.bounds.width - 12)
        if label.intrinsicContentSize.width + 18 > limit, let person = button.person {
            let name = text.hasPrefix(person.email) ? person.email : person.name
            if text.hasPrefix(name) {
                let detail = text.dropFirst(name.count)
                for n in stride(from: min(16, name.count / 2), through: 2, by: -2) {
                    label.stringValue = "\(name.prefix(n))…\(name.suffix(n))\(detail)"
                    if label.intrinsicContentSize.width + 18 <= limit { break }
                }
            }
        }
        let width = min(ceil(label.intrinsicContentSize.width) + 18, limit)
        let height = ceil(label.intrinsicContentSize.height) + 12
        let x = max(6, min(anchor.midX - width / 2, root.bounds.maxX - width - 6))
        let y = root.isFlipped ? anchor.maxY + 4 : anchor.minY - height - 4
        frame = NSRect(x: floor(x), y: y, width: width, height: height)
        label.frame = bounds.insetBy(dx: 9, dy: 6)
        if superview !== root { root.addSubview(self) }
    }
}
