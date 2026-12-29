import AppKit

final class SelectionFormatLink: SelectionFormatPopoverSurface, NSTextFieldDelegate {
    let field = InlineTextField(placeholder: "https://")
    private let back = SelectionFormatButton("back", "돌아가기", "chevron.left")
    private let unlink = SelectionFormatButton("unlink", "링크 해제", "link.badge.minus")
    private let apply = SelectionFormatButton("apply", "링크 적용", "checkmark")
    var onSubmit: ((String?) -> Void)?
    var onCancel: (() -> Void)?
    var clearError: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        field.delegate = self
        field.setAccessibilityLabel("링크 주소")
        field.font = .r6Font(ofSize: 14)
        back.invoke = { [weak self] in self?.cancel() }
        unlink.invoke = { [weak self] in self?.submit(unlink: true) }
        apply.invoke = { [weak self] in self?.submit() }
        for view in [back, field, unlink, apply] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let side = SelectionFormatLayout.side
        back.frame = NSRect(x: 4, y: 4, width: side, height: side)
        apply.frame = NSRect(x: bounds.maxX - side - 4, y: 4, width: side, height: side)
        unlink.frame = apply.frame.offsetBy(dx: -side, dy: 0)
        let left = back.frame.maxX + 4
        let right = unlink.isHidden ? apply.frame.minX : unlink.frame.minX
        let height = field.fittingSize.height
        field.frame = NSRect(x: left, y: (bounds.height - height) / 2, width: max(0, right - left - 4), height: height)
    }

    func begin(_ value: String?, canUnlink: Bool, detected: String?) {
        unlink.isHidden = !canUnlink
        let label = detected.map { "자동 감지 주소로 돌아가기  " + $0 } ?? "링크 해제"
        unlink.toolTip = label
        unlink.setAccessibilityLabel(label)
        field.stringValue = value ?? (canUnlink ? nil : detected) ?? ""
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    func controlTextDidChange(_ obj: Notification) { clearError?() }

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
