import AppKit

final class AttachmentDisplayEditor: NSView, NSTextFieldDelegate {
    private let original: WorkspacePart
    let name: InlineTextField
    let width: InlineTextField
    let caption: InlineTextField
    private let labels = ["표시 이름", "너비", "설명"].map { NSTextField.r6Label($0) }
    private let status = NSTextField.r6Label("이 위치에만 적용")
    private let cancel = WorkspaceButton("취소")
    private let apply = WorkspacePrimaryButton("적용")
    private var panel: EditorInlinePanel? { superview as? EditorInlinePanel }

    override var isFlipped: Bool { true }

    init(part: WorkspacePart) {
        original = part
        name = InlineTextField(placeholder: "표시 이름", value: part.name ?? "")
        width = InlineTextField(placeholder: "자동 · 48~480pt", value: part.width.map(String.init) ?? "")
        caption = InlineTextField(placeholder: "설명", value: part.caption ?? "")
        super.init(frame: .zero)
        width.setAccessibilityLabel("너비")
        width.setAccessibilityHelp("48~480pt 범위의 정수를 입력하거나 비워 두세요.")
        for field in [name, width, caption] {
            field.delegate = self
            addSubview(field)
        }
        for label in labels {
            label.font = .r6Font(ofSize: 12)
            addSubview(label)
        }
        status.textColor = .secondaryLabelColor
        status.font = .r6Font(ofSize: 11)
        status.lineBreakMode = .byTruncatingTail
        addSubview(status)
        apply.target = self
        apply.action = #selector(submit)
        apply.isBordered = false
        cancel.target = self
        cancel.action = #selector(dismiss)
        addSubview(cancel)
        addSubview(apply)
        name.nextKeyView = width
        width.nextKeyView = caption
        caption.nextKeyView = apply
        apply.nextKeyView = cancel
        cancel.nextKeyView = name
    }

    required init?(coder: NSCoder) { nil }

    func present(in editor: OutlineEditor, at index: Int, focusing field: InlineTextField? = nil) {
        let input = field ?? name
        guard let panel = EditorInlinePanel(in: editor, at: index, form: self, input: input,
                                            height: { _ in 111 }) else { return }
        panel.focus()
        input.selectText(nil)
    }

    override func layout() {
        super.layout()
        var top: CGFloat = 0
        for (field, label) in zip([name, width, caption], labels) {
            label.frame = NSRect(x: 2, y: top + 3, width: 54, height: 19)
            field.frame = NSRect(x: 60, y: top, width: max(0, bounds.width - 60), height: 24)
            top += 27
        }
        status.frame = NSRect(x: 2, y: top + 7, width: max(0, bounds.width - 132), height: 17)
        cancel.frame = NSRect(x: bounds.width - 128, y: top, width: 60, height: 29)
        apply.frame = NSRect(x: bounds.width - 62, y: top + 1, width: 62, height: 28)
    }

    func controlTextDidChange(_ obj: Notification) {
        status.textColor = .secondaryLabelColor
        status.stringValue = "이 위치에만 적용"
        status.toolTip = nil
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.insertNewline(_:)): submit()
        case #selector(NSResponder.cancelOperation(_:)): dismiss()
        default: return false
        }
        return true
    }

    @objc private func dismiss() { panel?.close() }

    @objc func submit() {
        guard let panel else { return }
        for field in [name, width, caption] {
            if (field.currentEditor() as? NSTextView)?.hasMarkedText() == true { return }
        }
        let value = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let requested = width.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            guard !value.isEmpty else { throw WorkspaceIssue("이름을 입력하세요.") }
            guard requested.isEmpty || (48...480).contains(Int(requested) ?? 0) else {
                throw WorkspaceIssue("너비는 48~480pt")
            }
            let (editor, index) = try panel.target()
            guard let storage = editor.textStorage, editor.workspace?.part(in: storage, at: index) == original,
                  editor.workspace?.pageTitle(for: original) == nil else {
                throw WorkspaceIssue("첨부가 바뀌었습니다.")
            }
            var updated = original
            updated.name = value
            updated.width = Int(requested)
            updated.caption = caption.stringValue.isEmpty ? nil : caption.stringValue
            if updated != original, original.type == .image {
                try editor.updateImage(at: index, original: original, updated: updated)
            } else if updated != original {
                editor.isOutlineMode = false
                editor.setSelectedRange(NSRange(location: index, length: 1))
                try editor.insertPart(updated)
            }
            panel.close()
        } catch {
            status.textColor = .systemRed
            status.stringValue = error.localizedDescription
            status.toolTip = error.localizedDescription
        }
    }
}
