import AppKit

final class InvitationPopoverButton: WorkspaceButton {
    override var acceptsFirstResponder: Bool { isEnabled }

    override func draw(_ dirtyRect: NSRect) {
        let button = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        let fill = image != nil ? NSColor.systemBlue : .controlBackgroundColor
        fill.withAlphaComponent(isEnabled ? 1 : 0.52).setFill()
        button.fill()
        if isHighlighted {
            NSColor.black.withAlphaComponent(0.08).setFill()
            button.fill()
        }
        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        button.stroke()

        let color: NSColor = image != nil ? .white : .labelColor
        let attributes: [NSAttributedString.Key: Any] = [.font: font ?? NSFont.r6Font(),
            .foregroundColor: color.withAlphaComponent(isEnabled ? 1 : 0.65)]
        let size = title.size(withAttributes: attributes)
        var x = bounds.midX - size.width / 2
        if let image, bounds.width >= size.width + 34 {
            x += 10
            image.draw(in: NSRect(x: x - 21, y: bounds.midY - 7, width: 14, height: 14), from: .zero,
                       operation: .sourceOver, fraction: isEnabled ? 1 : 0.65, respectFlipped: true, hints: nil)
        }
        title.draw(at: NSPoint(x: x, y: bounds.midY - size.height / 2), withAttributes: attributes)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76, 49:
            if !event.isARepeat { performClick(nil) }
        case 48:
            (target as? InvitationPopover)?.moveFocus(backward: event.modifierFlags.contains(.shift))
        case 53:
            (target as? InvitationPopover)?.cancelOperation(self)
        default:
            super.keyDown(with: event)
        }
    }
}

final class InvitationPopoverCard: NSView {
    let form = InvitationPopoverForm()
    let send = InvitationPopoverButton("초대 보내기")
    let close = InvitationPopoverButton("닫기")
    private let clock = NSImageView()
    private let expiry = NSTextField.r6Label("7일간 유효")
    private let scroll = NSScrollView()

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = form
        clock.image = NSImage(systemSymbolName: "clock", accessibilityDescription: nil)
        clock.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        clock.contentTintColor = .secondaryLabelColor
        clock.setAccessibilityElement(false)
        expiry.font = .r6Font(ofSize: 12)
        expiry.textColor = .secondaryLabelColor
        for button in [send, close] {
            button.isBordered = false
            button.font = .r6Font(ofSize: 13, weight: .medium)
        }
        send.image = NSImage(systemSymbolName: "paperplane", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [.white]))
        send.imagePosition = .imageLeading
        close.toolTip = "닫기 (Esc) · 이 창에서 초안을 이어 쓸 수 있습니다."
        for child in [scroll, clock, expiry, close, send] { addSubview(child) }
    }

    required init?(coder: NSCoder) { nil }

    func preferredSize() -> NSSize {
        let width: CGFloat = 364
        form.arrange(width: width)
        return NSSize(width: width, height: form.frame.height + 67)
    }

    override func layout() {
        super.layout()
        scroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(1, bounds.height - 67))
        send.frame = NSRect(x: bounds.maxX - 136, y: bounds.maxY - 49, width: 116, height: 32)
        close.frame = NSRect(x: send.frame.minX - 68, y: send.frame.minY, width: 60, height: 32)
        clock.frame = NSRect(x: 20, y: send.frame.midY - 8, width: 16, height: 16)
        expiry.frame = NSRect(x: 40, y: send.frame.midY - 9, width: 76, height: 18)
    }

    func scrollToTop() {
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}
