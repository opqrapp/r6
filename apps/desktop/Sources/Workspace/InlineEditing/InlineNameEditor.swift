import AppKit

private final class InlineTextCell: NSTextFieldCell {
    private let editor = QuickMoveEditor(frame: .zero)

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        editor.isFieldEditor = true
        return editor
    }
}

final class InlineTextField: NSTextField {
    init(placeholder: String, value: String = "") {
        super.init(frame: .zero)
        cell = InlineTextCell(textCell: "")
        isEditable = true
        isBezeled = true
        bezelStyle = .roundedBezel
        usesSingleLineMode = true
        cell?.wraps = false
        cell?.isScrollable = true
        font = .r6Font(ofSize: 13)
        stringValue = value
        placeholderString = placeholder
        setAccessibilityLabel(placeholder)
    }

    required init?(coder: NSCoder) { nil }
}

private final class InlineActionButton: WorkspaceButton {
    override var acceptsFirstResponder: Bool { isEnabled }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: performClick(nil)
        case 53: (superview as? InlineNameEditor)?.cancel()
        default: super.keyDown(with: event)
        }
    }
}

/// The caller owns the destination and the draft until a successful write or cancellation.
final class InlineNameEditor: NSView, NSTextFieldDelegate {
    let field: NSTextField
    let confirm: NSButton = InlineActionButton()
    private let dismiss = InlineActionButton()
    private let icon = NSImageView()
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    var errorPopover: SidebarNameErrorPopover?
    private let requiresButton: Bool
    var onSubmit: ((String) -> Void)?
    var onCancel: (() -> Void)?
    var onHeightChange: (() -> Void)?
    var suppressBlur = false
    private(set) var cancellingOnBlur = false
    var isBusy = false {
        didSet {
            field.isEnabled = !isBusy
            dismiss.isEnabled = !isBusy
            updateButton()
        }
    }

    override var isFlipped: Bool { true }

    init(placeholder: String, value: String = "", symbol: String? = nil,
         detail: String? = nil, actionTitle: String? = nil) {
        field = InlineTextField(placeholder: placeholder, value: value)
        requiresButton = actionTitle != nil
        super.init(frame: .zero)
        field.delegate = self
        if let symbol { icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        icon.contentTintColor = .secondaryLabelColor
        for button in [confirm, dismiss] {
            button.isBordered = false
            button.target = self
            button.title = ""
            button.font = .r6Font(ofSize: 12, weight: .medium)
        }
        if let actionTitle {
            confirm.title = actionTitle
        } else {
            confirm.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "확인")
        }
        confirm.contentTintColor = .controlAccentColor
        confirm.action = #selector(submit)
        confirm.toolTip = actionTitle ?? "확인"
        confirm.setAccessibilityLabel(confirm.toolTip)
        dismiss.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "취소")
        dismiss.contentTintColor = .secondaryLabelColor
        dismiss.action = #selector(cancel)
        dismiss.toolTip = "취소"
        dismiss.setAccessibilityLabel("취소")
        detailLabel.stringValue = detail ?? ""
        detailLabel.textColor = .secondaryLabelColor
        errorLabel.textColor = .systemRed
        for label in [detailLabel, errorLabel] {
            label.font = .r6Font(ofSize: 12)
            label.isHidden = label.stringValue.isEmpty
        }
        for view in [icon, field, confirm, dismiss, detailLabel, errorLabel] { addSubview(view) }
        updateButton()
    }

    required init?(coder: NSCoder) { nil }

    func focus() {
        guard !isBusy, field.currentEditor() == nil, let window else { return }
        window.makeFirstResponder(field)
        field.selectText(nil)
    }

    private func labelHeight(_ label: NSTextField, width: CGFloat) -> CGFloat {
        guard !label.isHidden, width > 0 else { return 0 }
        let bounds = NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
        return ceil(label.cell?.cellSize(forBounds: bounds).height ?? 16) + 4
    }

    func height(for width: CGFloat) -> CGFloat {
        28 + labelHeight(detailLabel, width: width) + labelHeight(errorLabel, width: width)
    }

    override func layout() {
        super.layout()
        let left: CGFloat = icon.image == nil || bounds.width < 150 ? 0 : 20
        icon.frame = NSRect(x: 1, y: 6, width: max(0, left - 4), height: 16)
        let buttonWidth: CGFloat = requiresButton ? max(32, confirm.intrinsicContentSize.width + 6) : 22
        dismiss.frame = NSRect(x: bounds.width - 22, y: 2, width: 22, height: 24)
        confirm.frame = NSRect(x: dismiss.frame.minX - buttonWidth, y: 2, width: buttonWidth, height: 24)
        field.frame = NSRect(x: left, y: 2, width: max(0, confirm.frame.minX - left - 1), height: 24)
        var y: CGFloat = 28
        for label in [detailLabel, errorLabel] {
            let height = labelHeight(label, width: bounds.width)
            label.frame = NSRect(x: 0, y: y, width: bounds.width, height: height)
            y += height
        }
    }

    func showError(_ message: String) {
        showError(message, title: "이름을 저장하지 못했습니다", action: "이름 수정") { [weak self] in
            self?.field.selectText(nil)
        }
    }

    func showError(_ message: String, title: String, action: String, perform: @escaping () -> Void) {
        isBusy = false
        field.setAccessibilityHelp(message.isEmpty ? nil : message)
        if let errorPopover {
            errorPopover.present(for: self, title: title, message: message, action: action, perform: perform)
            return
        }
        errorLabel.stringValue = message
        errorLabel.isHidden = message.isEmpty
        needsLayout = true
        onHeightChange?()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { errorPopover?.close() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidHide() {
        errorPopover?.close()
        super.viewDidHide()
    }

    private func clearSidebarError() {
        guard let errorPopover else { return }
        if errorPopover.isShown { errorPopover.close() }
        field.setAccessibilityHelp(nil)
    }

    private var trimmed: String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func updateButton() {
        confirm.isEnabled = !isBusy && !trimmed.isEmpty
    }

    @objc func submit() {
        guard !isBusy, !trimmed.isEmpty, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        clearSidebarError()
        onSubmit?(trimmed)
    }

    @objc func cancel() {
        guard !isBusy else { return }
        clearSidebarError()
        onCancel?()
    }

    func controlTextDidChange(_ obj: Notification) {
        updateButton()
        clearSidebarError()
        if !errorLabel.isHidden { showError("") }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard !suppressBlur, !isBusy, trimmed.isEmpty else { return }
        // Let the destination of the click finish becoming first responder before removing a row.
        DispatchQueue.main.async { [weak self] in
            guard let self, !suppressBlur, !isBusy, trimmed.isEmpty,
                  field.currentEditor() == nil, window != nil else { return }
            cancellingOnBlur = true
            cancel()
            cancellingOnBlur = false
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.insertNewline(_:)):
            if requiresButton {
                if confirm.isEnabled { window?.makeFirstResponder(confirm) }
            } else { submit() }
        case #selector(NSResponder.cancelOperation(_:)): cancel()
        default: return false
        }
        return true
    }
}
