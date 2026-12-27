import AppKit

final class InvitationPopover: NSPopover, NSPopoverDelegate, NSTextFieldDelegate, NSTextViewDelegate {
    private let card = InvitationPopoverCard()
    private let edits = UndoManager()
    var onClose: ((Bool) -> Void)?
    var onSend: ((String, String) -> Void)?

    var window: NSWindow? { card.window }
    var emailField: NSTextField { card.form.email }
    var messageField: NSTextView { card.form.message }
    var sendButton: NSButton { card.send }
    var closeButton: NSButton { card.close }

    var isBusy = false {
        didSet {
            guard isBusy != oldValue else { return }
            if isBusy { window?.makeFirstResponder(nil) }
            emailField.isEnabled = !isBusy
            messageField.isEditable = !isBusy
            sendButton.isEnabled = !isBusy
            closeButton.isEnabled = !isBusy
            sendButton.title = isBusy ? "보내는 중…" : "초대 보내기"
        }
    }

    override init() {
        super.init()
        behavior = .transient
        animates = false
        let controller = NSViewController()
        controller.view = card
        contentViewController = controller
        card.setAccessibilityLabel("멤버 초대")
        emailField.delegate = self
        messageField.delegate = self
        closeButton.target = self
        closeButton.action = #selector(cancelOperation(_:))
        sendButton.target = self
        sendButton.action = #selector(submit)
    }

    required init?(coder: NSCoder) { nil }

    func present(relativeTo view: NSView, rect: NSRect, organization: String, inviter: String,
                 email: String, message: String) {
        guard !isShown, view.window?.isVisible == true, rect.intersects(view.visibleRect) else { return }
        card.form.configure(organization: organization, inviter: inviter)
        emailField.stringValue = email
        messageField.string = message
        messageField.setSelectedRange(NSRange(location: message.utf16.count, length: 0))
        edits.removeAllActions()
        clearError()
        delegate = self
        contentSize = card.preferredSize()
        show(relativeTo: rect, of: view, preferredEdge: SidebarLayout.popoverEdge(for: view))
        card.scrollToTop()
        focus(emailField)
    }

    func reanchor(to rect: NSRect) {
        guard isShown, !rect.isEmpty, rect != positioningRect else { return }
        positioningRect = rect
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool { !isBusy }

    func popoverDidClose(_ notification: Notification) {
        // AppKit also calls the subclass after dismiss() has cleared the delegate.
        guard delegate === self else { return }
        onClose?(false)
    }

    func dismiss() {
        delegate = nil
        if isShown { close() }
        isBusy = false
    }

    override func cancelOperation(_ sender: Any?) {
        guard isShown, !isBusy, !composing else { return }
        dismiss()
        onClose?(true)
    }

    private var composing: Bool {
        (emailField.currentEditor() as? NSTextView)?.hasMarkedText() == true || messageField.hasMarkedText()
    }

    private func focus(_ view: NSView) {
        guard isShown, !isBusy else { return }
        window?.makeFirstResponder(view)
        view.scrollToVisible(view.bounds)
        card.form.needsDisplay = true
    }

    func moveFocus(backward: Bool) {
        let fields: [NSView] = [emailField, messageField, closeButton, sendButton]
        let position = fields.firstIndex { $0 === window?.firstResponder } ?? 0
        let offset = backward ? fields.count - 1 : 1
        focus(fields[(position + offset) % fields.count])
    }

    @objc private func submit() {
        guard isShown, !isBusy, !composing, let email = checkedEmail() else { return }
        do {
            let message = try AccountAPI.invitationMessage(messageField.string)
            onSend?(email, message)
        } catch {
            showError(error.localizedDescription, field: messageField)
        }
    }

    private func checkedEmail() -> String? {
        do {
            let address = try AccountAPI.invitationEmail(emailField.stringValue)
            let domain = address.split(separator: "@").last?.split(separator: ".", omittingEmptySubsequences: false)
            guard let domain, domain.count > 1, !domain.contains(where: \.isEmpty) else {
                throw WorkspaceIssue("이메일 주소를 확인하세요.")
            }
            return address
        } catch {
            let empty = emailField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            showError(empty ? "초대할 이메일을 입력하세요." : "이메일 주소를 확인하세요.")
            return nil
        }
    }

    func showError(_ message: String) {
        showError(message, field: emailField)
    }

    private func showError(_ message: String, field: NSView) {
        isBusy = false
        card.form.messageError = field === messageField
        card.form.error.stringValue = message
        card.form.error.isHidden = false
        field.setAccessibilityHelp(message)
        contentSize = card.preferredSize()
        focus(field)
        card.form.error.scrollToVisible(card.form.error.bounds)
    }

    private func clearError() {
        guard !card.form.error.isHidden else { return }
        card.form.error.isHidden = true
        card.form.error.stringValue = ""
        emailField.setAccessibilityHelp(nil)
        messageField.setAccessibilityHelp(card.form.messageHelp)
        if isShown { contentSize = card.preferredSize() }
    }

    func undoManager(for view: NSTextView) -> UndoManager? { edits }

    func controlTextDidChange(_ obj: Notification) { clearError() }
    func controlTextDidBeginEditing(_ obj: Notification) { card.form.needsDisplay = true }
    func controlTextDidEndEditing(_ obj: Notification) { card.form.needsDisplay = true }
    func textDidBeginEditing(_ notification: Notification) { card.form.needsDisplay = true }
    func textDidEndEditing(_ notification: Notification) { card.form.needsDisplay = true }

    func textDidChange(_ notification: Notification) {
        clearError()
        card.form.needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if command == #selector(insertNewline(_:)) {
            if checkedEmail() != nil { focus(sendButton) }
            return true
        }
        return self.textView(textView, doCommandBy: command)
    }

    func textView(_ textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(insertTab(_:)): moveFocus(backward: false)
        case #selector(insertBacktab(_:)): moveFocus(backward: true)
        case #selector(cancelOperation(_:)): cancelOperation(nil)
        default: return false
        }
        return true
    }
}
