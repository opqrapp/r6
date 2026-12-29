import AppKit

/// The form moves with its editor, not with the panel that originally contained the tab.
final class PrivateTabForm: NSView {
    weak var editor: OutlineEditor?
    let name: InlineNameEditor?
    private let notice = NSTextField(wrappingLabelWithString: "")
    private let cancelButton = WorkspaceButton("취소", target: nil)
    private let discardButton = WorkspaceButton("모든 기기에서 닫기", target: nil)
    var onDiscard: (() -> Void)?
    override var isFlipped: Bool { true }

    init(editor: OutlineEditor, message: String, name: InlineNameEditor? = nil) {
        self.editor = editor
        self.name = name
        super.init(frame: .zero)
        notice.stringValue = message
        notice.font = .r6Font(ofSize: 13, weight: .medium)
        notice.textColor = .padoInk
        addSubview(notice)
        if let name {
            addSubview(name)
            name.onHeightChange = { [weak self] in (self?.superview as? PaneTile)?.placeContent() }
            name.onCancel = { [weak self] in self?.dismiss() }
        } else {
            cancelButton.target = self
            cancelButton.action = #selector(dismiss)
            cancelButton.keyEquivalent = "\u{1b}"
            discardButton.target = self
            discardButton.action = #selector(discard)
            discardButton.hasDestructiveAction = true
            addSubview(cancelButton)
            addSubview(discardButton)
        }
    }

    required init?(coder: NSCoder) { nil }

    func place(in body: NSRect) -> NSRect {
        let width = max(1, body.width - 28)
        let size = notice.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude))
        let height = ceil(size.height)
        let input = name?.height(for: width) ?? 32
        let (panel, rest) = body.divided(atDistance: height + input + 18, from: .minYEdge)
        frame = panel
        notice.frame = NSRect(x: 14, y: 4, width: width, height: height)
        let y = 8 + height
        if let name {
            name.frame = NSRect(x: 14, y: y, width: width, height: input)
        } else {
            discardButton.frame = NSRect(x: bounds.width - 161, y: y, width: 153, height: input)
            cancelButton.frame = NSRect(x: discardButton.frame.minX - 66, y: y, width: 66, height: input)
        }
        return rest
    }

    func present() {
        guard let editor, let session = editor.documentSession,
              let owner = editor.window?.windowController as? WorkspaceWindow else { return }
        session.privateForm = self
        owner.paneView.render(in: owner)
        if let name { name.focus() } else { window?.makeFirstResponder(cancelButton) }
    }

    @objc func dismiss() {
        guard let editor, let session = editor.documentSession, session.privateForm === self else { return }
        let refocus = name?.cancellingOnBlur != true
        session.privateForm = nil
        let owner = editor.window?.windowController as? WorkspaceWindow
        if let owner { owner.paneView.render(in: owner) }
        if refocus, owner?.editor === editor { editor.window?.makeFirstResponder(editor) }
    }

    @objc private func discard() {
        dismiss()
        onDiscard?()
    }
}
