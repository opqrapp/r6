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
            alert.informativeText = "대화에서 이 댓글을 지웁니다. 답글과 변경 이력에 저장된 원문은 남습니다."
            alert.addButton(withTitle: "취소")
            alert.addButton(withTitle: "삭제").hasDestructiveAction = true
        }
        return alert.runModal() == .alertSecondButtonReturn
    }
}

final class CommentOptions: NSButton {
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
