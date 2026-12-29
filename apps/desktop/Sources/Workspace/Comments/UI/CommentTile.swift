import AppKit

/// A labeled action has a single hit target and keyboard stop, including all its labels.
final class CommentTile: WorkspaceButton {
    private let activate: () -> Void

    init(_ content: NSView, label: String, action: @escaping () -> Void) {
        activate = action
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setAccessibilityLabel(label)
        target = self
        self.action = #selector(open)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }
    @objc private func open() { activate() }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .carriageReturn, .enter: performClick(nil)
        default: super.keyDown(with: event)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted {
            NSColor.selectedContentBackgroundColor.withAlphaComponent(0.12).setFill()
            bounds.fill()
        }
        if window?.firstResponder === self {
            NSColor.controlAccentColor.setStroke()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4).stroke()
        }
    }
}

// Only update the link. Rebuilding the conversation would disturb a reply in progress.
@MainActor
struct CommentQuote {
    let anchor: CommentAnchor
    let button: NSButton
    let status: NSTextField
    let row: NSView

    func refresh(in editor: OutlineEditor?, change: WorkspaceChange = .all) {
        if case .content(let index, _) = change, let editor,
           let id = editor.workspace?.ids[editor.outline.rows[index].id],
           !anchor.segments.contains(where: { $0.rowID == id }) { return }
        let found = editor?.hasCommentTarget(anchor.displayAnchor) == true
        let title = found ? "본문으로 이동 ↗" : "원문 위치를 찾을 수 없음"
        guard status.stringValue != title else { return }
        status.stringValue = title
        status.isHidden = found
        button.toolTip = title + " · " + anchor.quote
        button.setAccessibilityLabel(title + " · " + anchor.quote)
    }
}
