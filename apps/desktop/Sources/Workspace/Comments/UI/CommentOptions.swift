import AppKit

enum CommentAction {
    case edit, delete, discard

    @MainActor
    func confirmDeletion() -> Bool {
        let alert = NSAlert()
        if self == .discard {
            alert.messageText = "전송을 취소할까요?"
            alert.informativeText = "이 Mac에서 전송에 실패한 내용만 지웁니다. 이미 전송된 댓글은 그대로 남습니다."
            alert.addButton(withTitle: "유지")
            alert.addButton(withTitle: "전송 취소").hasDestructiveAction = true
        } else {
            alert.messageText = "이 댓글을 삭제할까요?"
            alert.informativeText = "토의에서 이 댓글을 지웁니다. 다른 댓글과 변경 이력에 저장된 원문은 남습니다."
            alert.addButton(withTitle: "취소")
            alert.addButton(withTitle: "삭제").hasDestructiveAction = true
        }
        return alert.runModal() == .alertSecondButtonReturn
    }
}

/// Keep hover controls in the keyboard loop and accessibility tree.
class CommentHoverButton: WorkspaceButton {
    private weak var trackedRow: NSView?
    private var tracking: NSTrackingArea?
    private var hovered = false

    func revealOnHover(in row: NSView?) {
        if let tracking { trackedRow?.removeTrackingArea(tracking) }
        trackedRow = row
        tracking = nil
        hovered = false
        needsDisplay = true
        guard let row else { return }
        let options: NSTrackingArea.Options = [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited]
        let area = NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil)
        tracking = area
        row.addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        needsDisplay = true
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func draw(_ dirtyRect: NSRect) {
        if trackedRow == nil || hovered || isHighlighted || window?.firstResponder === self {
            super.draw(dirtyRect)
        }
    }
}

final class CommentOptions: CommentHoverButton {
    private let choose: (CommentAction) -> Void

    init(_ choose: @escaping (CommentAction) -> Void, discard: Bool) {
        self.choose = choose
        super.init(frame: .zero)
        isBordered = false
        target = self
        if discard {
            title = "전송 취소"
            font = .r6Font(ofSize: 12)
            action = #selector(discardFailedOperation)
            return
        }
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
        contentTintColor = .secondaryLabelColor
        toolTip = "내 댓글 관리"
        setAccessibilityLabel(toolTip)
        widthAnchor.constraint(equalToConstant: 24).isActive = true
        heightAnchor.constraint(equalToConstant: 22).isActive = true
        action = #selector(showOptions)
        let options = NSMenu.r6Menu()
        for (title, symbol, action) in [("댓글 수정…", "pencil", #selector(editComment)),
                                         ("댓글 삭제…", "trash", #selector(deleteComment))] {
            let item = options.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.target = self
        }
        menu = options
    }

    required init?(coder: NSCoder) { nil }

    @objc private func showOptions() {
        menu?.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.minY), in: self)
    }

    @objc private func editComment() { choose(.edit) }
    @objc private func deleteComment() { choose(.delete) }
    @objc private func discardFailedOperation() { choose(.discard) }
}

/// Keep failed text copyable even if the thread no longer accepts replies.
final class CopyCommentButton: WorkspaceButton {
    private let body: String

    init(_ body: String) {
        self.body = body
        super.init(frame: .zero)
        title = "복사"
        font = .r6Font(ofSize: 12)
        isBordered = false
        contentTintColor = .controlAccentColor
        setAccessibilityLabel("전송 실패한 댓글 복사")
        target = self
        action = #selector(copyBody)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func copyBody() {
        NSPasteboard.general.clearContents()
        if !NSPasteboard.general.setString(body, forType: .string) { NSSound.beep() }
    }
}

/// The action travels with its discussion, even when other rows scroll under the panel title.
final class CommentResolveButton: CommentHoverButton {
    let reopens: Bool
    private let toggle: () -> Void

    init(resolved: Bool, toggle: @escaping () -> Void) {
        reopens = resolved
        self.toggle = toggle
        super.init(frame: .zero)
        isBordered = false
        imagePosition = .imageOnly
        let icon = resolved ? "arrow.uturn.backward.circle" : "checkmark.circle"
        image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        contentTintColor = resolved ? .controlAccentColor : .secondaryLabelColor
        toolTip = resolved ? "토의 다시 열기" : "토의 해결"
        setAccessibilityLabel(toolTip)
        widthAnchor.constraint(equalToConstant: 24).isActive = true
        heightAnchor.constraint(equalToConstant: 22).isActive = true
        target = self
        action = #selector(toggleResolved)
    }

    required init?(coder: NSCoder) { nil }
    @objc private func toggleResolved() { toggle() }
}
