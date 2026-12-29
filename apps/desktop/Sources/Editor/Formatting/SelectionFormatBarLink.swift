import AppKit

extension SelectionFormatBar {
    func linkScopeMenu() -> NSMenu {
        let menu = NSMenu.r6Menu()
        let whole = WebLinkCommands.edit.current.menuItem(action: #selector(editEntireLink))
        whole.title = "링크 전체 주소 편집…"
        whole.target = self
        menu.addItem(whole)
        let selected = menu.addItem(withTitle: "선택한 글자에만 링크 적용…", action: #selector(editSelectedLink),
                                    keyEquivalent: "")
        selected.target = self
        return menu
    }

    @objc private func editEntireLink() { _ = onAction?(.link) }
    @objc private func editSelectedLink() { beginLink() }
}

final class SelectionFormatLink: SelectionFormatPopoverSurface, NSTextFieldDelegate {
    let field = InlineTextField(placeholder: "https://")
    private let addressFont = NSFont.r6Font(ofSize: 15)
    private let back = SelectionFormatButton("back", "돌아가기", "chevron.left")
    private let unlink = SelectionFormatButton("unlink", "링크 해제", title: "링크 해제")
    private let unlinkWidth: CGFloat = 76
    private let apply = SelectionFormatButton("apply", "링크 적용", "checkmark")
    var onSubmit: ((String?) -> Void)?
    var onCancel: (() -> Void)?
    var onChange: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        field.delegate = self
        field.setAccessibilityLabel("링크 주소")
        field.font = addressFont
        back.invoke = { [weak self] in self?.cancel() }
        unlink.invoke = { [weak self] in self?.submit(unlink: true) }
        apply.invoke = { [weak self] in self?.submit() }
        for view in [back, field, unlink, apply] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    var preferredWidth: CGFloat {
        let value = field.currentEditor()?.string ?? field.stringValue
        // Measure the rendered URL, including fallback fonts, with room for the bezel and caret.
        let sample = value.utf8.prefix(2048)
        let text = (String(decoding: sample, as: UTF8.self) as NSString).size(withAttributes: [.font: addressFont]).width
        let buttons = 2 * SelectionFormatLayout.side + (unlink.isHidden ? 0 : unlinkWidth)
        return text + 32 + buttons + 16
    }

    override func layout() {
        super.layout()
        let compact = bounds.width < 260
        let side = compact ? 28 : SelectionFormatLayout.side
        let width = compact ? 44 : unlinkWidth
        let title = compact ? "해제" : "링크 해제"
        if unlink.title != title { unlink.title = title }
        back.frame = NSRect(x: 4, y: 4, width: side, height: SelectionFormatLayout.side)
        apply.frame = NSRect(x: bounds.maxX - side - 4, y: 4, width: side, height: SelectionFormatLayout.side)
        unlink.frame = NSRect(x: apply.frame.minX - width, y: 4, width: width, height: SelectionFormatLayout.side)
        let left = back.frame.maxX + 4
        let right = unlink.isHidden ? apply.frame.minX : unlink.frame.minX
        let height = field.fittingSize.height
        field.frame = NSRect(x: left, y: (bounds.height - height) / 2, width: max(0, right - left - 4), height: height)
    }

    func prepare(_ value: String?, canUnlink: Bool) {
        unlink.isHidden = !canUnlink
        field.stringValue = value ?? ""
        needsLayout = true
    }

    func focus() {
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    func controlTextDidChange(_ obj: Notification) { onChange?() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.insertNewline(_:)): submit()
        case #selector(NSResponder.cancelOperation(_:)): cancel()
        default: return false
        }
        return true
    }

    private func submit(unlink: Bool = false) {
        guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        let value = field.currentEditor()?.string ?? field.stringValue
        onSubmit?(unlink ? nil : value.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func cancel() {
        guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        onCancel?()
    }
}
