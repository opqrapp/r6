import AppKit

enum CommentAction {
    case edit, delete

    @MainActor
    static func confirmDeletion() -> Bool {
        let alert = NSAlert()
        alert.messageText = "이 댓글을 삭제할까요?"
        alert.informativeText = "대화에서 이 댓글을 지웁니다. 답글과 변경 이력에 저장된 원문은 남습니다."
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "삭제").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
}

final class CommentOptions: NSButton {
    private let choose: (CommentAction) -> Void

    init(_ choose: @escaping (CommentAction) -> Void) {
        self.choose = choose
        super.init(frame: .zero)
        isBordered = false
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
        contentTintColor = .secondaryLabelColor
        toolTip = "내 댓글 관리"
        setAccessibilityLabel(toolTip)
        widthAnchor.constraint(equalToConstant: 24).isActive = true
        heightAnchor.constraint(equalToConstant: 22).isActive = true
        target = self
        action = #selector(showOptions)
        let options = NSMenu()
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
}
