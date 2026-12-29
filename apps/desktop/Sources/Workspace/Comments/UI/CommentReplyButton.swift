import AppKit

/// The preview is a button so clicking a draft cannot reposition the saved caret.
final class CommentReplyButton: WorkspaceButton {
    var onCancel: (() -> Void)?
    private var activate: (() -> Void)?
    private let avatar = NSTextField(labelWithString: "나")
    private let pencil = NSImageView()
    private let draft = NSTextField(labelWithString: "초안")
    private let preview = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        isBordered = false
        title = ""
        avatar.font = .r6Font(ofSize: 11, weight: .medium)
        avatar.alignment = .center
        avatar.setAccessibilityElement(false)
        pencil.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)
        pencil.contentTintColor = .systemOrange
        draft.font = .r6Font(ofSize: 12, weight: .medium)
        draft.textColor = .systemOrange
        preview.font = .r6Font(ofSize: 14)
        preview.lineBreakMode = .byTruncatingTail
        preview.maximumNumberOfLines = 1
        for view in [avatar, pencil, draft, preview] { addSubview(view) }
    }

    convenience init(draft: String?, action: @escaping () -> Void) {
        self.init()
        activate = action
        target = self
        self.action = #selector(open)
        heightAnchor.constraint(equalToConstant: 34).isActive = true
        show(draft ?? "")
    }

    required init?(coder: NSCoder) { nil }
    @objc private func open() { activate?() }
    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    func show(_ text: String, placeholder: String = "댓글 남기기…") {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let empty = trimmed.isEmpty
        avatar.isHidden = !empty
        pencil.isHidden = empty
        draft.isHidden = empty
        preview.textColor = empty ? .secondaryLabelColor : .labelColor
        preview.stringValue = empty ? placeholder : String(trimmed.prefix(160)).replacingOccurrences(of: "\n", with: " ")
        setAccessibilityLabel(empty ? placeholder : "초안 이어 쓰기 · " + preview.stringValue)
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let y = floor(bounds.midY)
        let inset: CGFloat = activate == nil ? 6 : 0
        avatar.frame = NSRect(x: inset, y: y - 8, width: 22, height: 16)
        pencil.frame = NSRect(x: inset + 3, y: y - 9, width: 18, height: 18)
        draft.frame = NSRect(x: inset + 25, y: y - 8, width: 28, height: 16)
        let x = inset + (draft.isHidden ? 28 : 59)
        preview.frame = NSRect(x: x, y: y - 10, width: max(0, bounds.width - x - 7), height: 20)
    }

    override func draw(_ dirtyRect: NSRect) {
        if !avatar.isHidden {
            NSColor.systemPurple.withAlphaComponent(0.28).setFill()
            NSBezierPath(ovalIn: avatar.frame.insetBy(dx: 0, dy: -3)).fill()
        }
        if isHighlighted || window?.firstResponder === self {
            let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
            NSColor.controlAccentColor.withAlphaComponent(0.08).setFill()
            box.fill()
            NSColor.controlAccentColor.setStroke()
            box.stroke()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, let onCancel { onCancel(); return }
        switch event.specialKey {
        case .carriageReturn, .enter: performClick(nil)
        default: super.keyDown(with: event)
        }
    }
}
