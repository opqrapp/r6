import AppKit

/// The button lives above the scroll view, outside the editor's text and undo history.
final class CommentShortcut: NSView {
    private let button = WorkspaceButton()
    private weak var editor: OutlineEditor?
    private var pending = false
    var canComment = true

    init(owner: WorkspaceWindow) {
        super.init(frame: NSRect(x: 0, y: 0, width: 78, height: 32))
        wantsLayer = true
        shadow = NSShadow()
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 5
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        let background = NSVisualEffectView(frame: bounds)
        background.material = .popover
        background.blendingMode = .withinWindow
        background.wantsLayer = true
        background.layer?.cornerRadius = 8
        background.layer?.masksToBounds = true
        addSubview(background)
        button.frame = bounds.insetBy(dx: 9, dy: 1)
        button.isBordered = false
        button.image = NSImage(systemSymbolName: "bubble.left", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.title = " 댓글"
        button.font = .systemFont(ofSize: 13, weight: .medium)
        button.toolTip = "댓글 추가 (⇧⌘M)"
        button.setAccessibilityLabel("선택 영역에 댓글 추가")
        button.target = owner
        button.action = #selector(owner.addComment(_:))
        background.addSubview(button)
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    func observe(_ next: OutlineEditor?, in body: NSView) {
        let center = NotificationCenter.default
        center.removeObserver(self)
        editor = next
        isHidden = true
        removeFromSuperview()
        guard let next, let clip = next.enclosingScrollView?.contentView else { return }
        body.addSubview(self)
        clip.postsBoundsChangedNotifications = true
        for name in [NSTextView.didChangeSelectionNotification, NSText.didEndEditingNotification] {
            center.addObserver(self, selector: #selector(schedule), name: name, object: next)
        }
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            center.addObserver(self, selector: #selector(schedule), name: name, object: clip)
        }
        schedule()
    }

    @objc private func schedule() {
        guard !pending else { return }
        guard let editor, editor.selectedRange().length > 0 else { isHidden = true; return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            self?.pending = false
            self?.reposition()
        }
    }

    func reposition() {
        isHidden = true
        guard canComment, let editor, editor.isEditable, let body = superview, window?.firstResponder === editor,
              !editor.isOutlineMode, editor.selectedRange().length > 0, let anchor = editor.selectedCommentAnchor,
              let rect = editor.commentRects(for: anchor, near: nil)?.target else { return }
        let clip = editor.enclosingScrollView?.contentView
        let area = clip.map { body.convert($0.bounds, from: $0) } ?? body.bounds
        let target = body.convert(rect, from: editor).intersection(area)
        guard !target.isEmpty else { return }
        let x = max(area.minX + 6, min(target.midX - frame.width / 2, area.maxX - frame.width - 6))
        let above = min(target.maxY + 5, area.maxY - frame.height - 1)
        let y = above >= target.maxY + 1 ? above : target.minY - frame.height - 5
        guard y >= area.minY else { return }
        setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
        isHidden = false
    }
}
