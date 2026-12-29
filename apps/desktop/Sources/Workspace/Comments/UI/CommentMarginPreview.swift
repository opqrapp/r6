import AppKit

/// A preview and its highlighted phrase share hover state. Clicking through
/// the preview delegates to the same path as clicking the phrase.
final class CommentMarginPreview: WorkspaceButton {
    private let thread: String
    private let anchor: CommentAnchor
    private var mark: NSTrackingArea?
    private var hovered = false

    init(thread: CommentThread, rows: CommentRows) {
        self.thread = thread.id
        anchor = thread.anchor
        super.init(frame: .zero)
        title = ""
        isBordered = false
        target = self
        action = #selector(open)
        identifier = NSUserInterfaceItemIdentifier("comment-margin-" + thread.id)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        let first = thread.messages.first { !$0.deleted && !$0.detachedEdit }
        let last = thread.messages.last { !$0.deleted && !$0.detachedEdit }
        var label = [anchor.quote]
        for message in [first, last?.id == first?.id ? nil : last].compactMap({ $0 }) {
            if message.id != first?.id, let count = rows.marginReplyCount(thread) {
                stack.addArrangedSubview(count)
            }
            let view = rows.message(message, choose: nil, maximumLines: 2)
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            label.append(message.body)
        }
        setAccessibilityLabel(label.joined(separator: " · "))
        let width = CommentMarginPlacement.width
        stack.widthAnchor.constraint(equalToConstant: width - 24).isActive = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12)
        ])
        frame.size = NSSize(width: width, height: ceil(stack.fittingSize.height) + 24)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow,
                                                             .inVisibleRect], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    func place(in editor: OutlineEditor, at frame: NSRect, phrase: NSRect) {
        if self.frame != frame { self.frame = frame }
        if superview !== editor { editor.addSubview(self, positioned: .below, relativeTo: nil) }
        guard mark?.rect != phrase else { return }
        clearMark()
        let area = NSTrackingArea(rect: phrase, options: [.mouseEnteredAndExited, .activeInKeyWindow],
                                  owner: self, userInfo: nil)
        editor.addTrackingArea(area)
        mark = area
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        clearMark()
        super.viewWillMove(toSuperview: newSuperview)
    }

    private func clearMark() {
        if let mark { superview?.removeTrackingArea(mark) }
        mark = nil
        hover(false)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseEntered(with event: NSEvent) { hover(true) }
    override func mouseExited(with event: NSEvent) { hover(false) }

    private func hover(_ value: Bool) {
        guard hovered != value, let editor = superview as? OutlineEditor else { return }
        hovered = value
        let highlights = editor.commentHighlights
        if value || highlights.hoveredThread == thread {
            highlights.hoveredThread = value ? thread : nil
            editor.needsDisplay = true
        }
        needsDisplay = true
    }

    @objc private func open() {
        guard let editor = superview as? OutlineEditor, editor.canFollow,
              let position = editor.commentPosition(for: anchor) else { return }
        editor.onOpenComment?(CommentHit(id: thread, position: position))
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        if hovered || isHighlighted {
            NSColor.secondaryLabelColor.withAlphaComponent(0.09).setFill()
            path.fill()
        }
        NSColor.separatorColor.setStroke()
        path.stroke()
    }
}
