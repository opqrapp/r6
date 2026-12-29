import AppKit

/// Only the edited binding owns a field editor. A recycled display cell must not inherit its draft.
final class ShortcutWhenCell: NSTableCellView, NSTextFieldDelegate {
    let command: DesktopCommand
    let field: InlineTextField
    let message = NSTextField(wrappingLabelWithString: "")
    private weak var owner: ShortcutTable?
    private let help = "Return으로 저장하고 Esc로 취소합니다. 조건을 비우면 항상 적용됩니다."
    var composing: Bool { (field.currentEditor() as? NSTextView)?.hasMarkedText() == true }
    override var isFlipped: Bool { true }

    init(command: DesktopCommand, text: String, owner: ShortcutTable) {
        self.command = command
        self.owner = owner
        field = InlineTextField(placeholder: "항상", value: text)
        super.init(frame: .zero)
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.setAccessibilityLabel("\(command.title) \(command.shortcut?.label ?? "") when 조건")
        field.setAccessibilityHelp(help)
        field.delegate = self
        addSubview(field)
        message.font = .r6Font(ofSize: 11)
        message.textColor = .systemRed
        message.maximumNumberOfLines = 4
        message.isHidden = true
        addSubview(message)
    }

    required init?(coder: NSCoder) { nil }

    func height(for width: CGFloat) -> CGFloat {
        guard !message.isHidden else { return 30 }
        let rect = NSRect(x: 0, y: 0, width: max(1, width - 10), height: .greatestFiniteMagnitude)
        return 34 + min(64, ceil(message.cell?.cellSize(forBounds: rect).height ?? 16))
    }

    override func layout() {
        super.layout()
        field.frame = NSRect(x: 2, y: message.isHidden ? bounds.midY - 12 : 3,
                             width: max(0, bounds.width - 4), height: 24)
        message.frame = NSRect(x: 5, y: 29, width: max(0, bounds.width - 10), height: max(0, bounds.height - 31))
    }

    private func showError(_ error: String) {
        message.stringValue = error
        message.toolTip = error
        message.isHidden = error.isEmpty
        field.setAccessibilityHelp(error.isEmpty ? help : error)
        owner?.resizeWhen(self)
        if !error.isEmpty {
            NSAccessibility.post(element: field, notification: .announcementRequested,
                                 userInfo: [.announcement: error, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    private func submit(_ text: String) {
        guard let owner, owner.whenCell === self else { return }
        guard owner.center.isConfigurable(command.id), owner.center.editorCommands.contains(command) else {
            showError("단축키가 변경되었습니다. Esc로 취소하고 다시 시도하세요.")
            return
        }
        let condition = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let error = owner.center.setWhen(condition, for: command) {
            showError(error)
            return
        }
        owner.finishWhen(self, saved: condition)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy action: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch action {
        case #selector(NSResponder.insertNewline(_:)): submit(textView.string)
        case #selector(NSResponder.cancelOperation(_:)): owner?.cancelWhen()
        default: return false
        }
        return true
    }

    func controlTextDidChange(_ notification: Notification) {
        if !message.isHidden, !composing { showError("") }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        // Finish the mouse or keyboard focus change before refreshing table rows.
        DispatchQueue.main.async { [weak self] in
            guard let self, field.currentEditor() == nil else { return }
            owner?.pauseWhen(self)
        }
    }
}
