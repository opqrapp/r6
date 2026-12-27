import AppKit

final class SidebarNameErrorPopover: NSPopover, NSPopoverDelegate {
    let actionButton = WorkspaceButton("")
    private var onAction: (() -> Void)?

    override init() {
        super.init()
        behavior = .transient
        animates = false
        delegate = self
        actionButton.target = self
        actionButton.action = #selector(performAction)
    }

    required init?(coder: NSCoder) { nil }

    func present(for editor: InlineNameEditor, title: String, message: String,
                 action: String, perform: @escaping () -> Void) {
        if isShown { close() }
        let anchor = editor.visibleRect.intersection(NSRect(x: 0, y: 0, width: editor.bounds.width, height: 28))
        guard !message.isEmpty, !anchor.isEmpty, editor.window?.isVisible == true else { return }

        let width: CGFloat = 290
        let label = NSTextField(wrappingLabelWithString: message)
        label.font = .r6Font(ofSize: 13)
        let box = NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
        let height = ceil(label.cell?.cellSize(forBounds: box).height ?? 18)
        actionButton.title = action
        actionButton.sizeToFit()
        actionButton.frame.origin = NSPoint(x: width - actionButton.frame.width, y: 0)
        label.frame = NSRect(x: 0, y: actionButton.frame.maxY + 12, width: width, height: height)
        let body = NSView(frame: NSRect(x: 0, y: 0, width: width, height: label.frame.maxY))
        body.addSubview(label)
        body.addSubview(actionButton)
        let detail = SettingsDetail(title, body: body, popover: self)
        contentSize = detail.view.frame.size
        contentViewController = detail
        onAction = { [weak editor] in
            guard let editor, !editor.isBusy, editor.window != nil,
                  (editor.field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            perform()
        }
        // AppKit can move focus to the popover button while the name is still being edited.
        let selection = editor.field.currentEditor()?.selectedRange
        show(relativeTo: anchor, of: editor, preferredEdge: SidebarLayout.popoverEdge(for: editor))
        if let selection, editor.field.currentEditor() == nil,
           editor.window?.makeFirstResponder(editor.field) == true {
            editor.field.currentEditor()?.selectedRange = selection
        }
    }

    @objc private func performAction() {
        guard isShown, let onAction else { return }
        close()
        onAction()
    }

    func popoverDidClose(_ notification: Notification) { onAction = nil }
}
