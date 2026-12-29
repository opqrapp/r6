import AppKit

/// A button is reused when the roster changes. A mouse-down never follows a replacement.
final class PresenceAvatar: NSButton {
    private var strip: PresenceAvatars? { superview as? PresenceAvatars }
    private var color = NSColor.padoSecondary
    private(set) var person: PresencePerson?
    private(set) var live = false
    private var following = false
    private var pressed = false
    private var pressedPerson: PresencePerson?
    var isEmphasized = false {
        didSet { if oldValue != isEmphasized { needsDisplay = true } }
    }

    init() {
        super.init(frame: .zero)
        isBordered = false
        target = self
        action = #selector(activate)
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]
        addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    func show(_ person: PresencePerson?, color: NSColor, text: String, help: String,
              live: Bool = false, following: Bool = false) {
        isHidden = false
        self.person = person
        self.color = color
        self.live = live
        self.following = following
        title = text
        // The strip shows one hint for both keyboard focus and hover.
        toolTip = person == nil || following ? help : nil
        setAccessibilityLabel(help)
        needsDisplay = true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if person == nil || live { addCursorRect(visibleRect, cursor: .pointingHand) }
    }

    override var acceptsFirstResponder: Bool { NSApp.currentEvent?.type != .leftMouseDown }

    override func mouseDown(with event: NSEvent) {
        pressed = true
        pressedPerson = live ? person : nil
        defer { pressed = false; pressedPerson = nil }
        super.mouseDown(with: event)
    }

    @objc private func activate() {
        guard !isHiddenOrHasHiddenAncestor, !pressed || pressedPerson == person else { return }
        strip?.activate(self)
    }

    override func mouseEntered(with event: NSEvent) { strip?.point(at: event) }
    override func mouseExited(with event: NSEvent) { strip?.point(at: event) }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        strip?.enter(self)
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        strip?.leave(self)
        DispatchQueue.main.async { [weak self] in self?.strip?.checkFocus() }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 123 || event.keyCode == 124),
           event.modifierFlags.intersection([.control, .command, .option, .shift]).isEmpty {
            strip?.move(from: self, right: event.keyCode == 124)
        } else {
            super.keyDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let past = person != nil && !live
        let fill = past ? NSColor.padoPaper.blended(withFraction: 0.18, of: color) ?? color : color
        let ink = past ? NSColor.padoInk.blended(withFraction: 0.35, of: color) ?? .padoInk : NSColor.white
        let capsule = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 13, yRadius: 13)
        (isHighlighted ? fill.highlight(withLevel: 0.24) ?? fill : fill).setFill()
        capsule.fill()
        (isEmphasized ? NSColor.padoSecondary : NSColor.padoPaper).setStroke()
        capsule.lineWidth = isEmphasized ? 1.5 : 2
        capsule.stroke()
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let small = bounds.height < 20
        let size: CGFloat = person == nil && title.count > 2 ? (small ? 7 : 8) : (following || small ? 10 : 12)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.r6Font(ofSize: size, weight: .semibold),
                                                   .foregroundColor: person == nil ? NSColor.padoInk : ink,
                                                   .paragraphStyle: paragraph]
        var rect = bounds.insetBy(dx: person == nil ? 0 : 3, dy: 0)
        if following && bounds.width > PresenceAvatarLayout.compactWidth {
            let x = NSRect(x: bounds.maxX - 21, y: bounds.midY - 7, width: 16, height: 15)
            "×".draw(in: x, withAttributes: attrs)
            rect.origin.x += 5
            rect.size.width = max(0, rect.width - 22)
        }
        if rect.width >= 8 {
            let height = title.size(withAttributes: attrs).height
            rect.origin.y = bounds.midY - height / 2
            rect.size.height = ceil(height)
            title.draw(in: rect, withAttributes: attrs)
        }
        if live && !following {
            let y: CGFloat = isFlipped ? bounds.maxY - 8 : 1
            let dot = NSBezierPath(ovalIn: NSRect(x: bounds.maxX - 10, y: y, width: 7, height: 7))
            NSColor.padoPaper.setStroke()
            dot.lineWidth = 2
            dot.stroke()
            NSColor.systemGreen.setFill()
            dot.fill()
        }
    }
}
