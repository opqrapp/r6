import AppKit

/// The form moves with its editor, not with the panel that originally contained the tab.
final class PrivateTabForm: NSView {
    weak var editor: OutlineEditor?
    let name: InlineNameEditor
    private let notice = NSTextField(wrappingLabelWithString: "")
    override var isFlipped: Bool { true }

    init(editor: OutlineEditor, message: String, name: InlineNameEditor) {
        self.editor = editor
        self.name = name
        super.init(frame: .zero)
        notice.stringValue = message
        notice.font = .r6Font(ofSize: 13, weight: .medium)
        notice.textColor = .padoInk
        addSubview(notice)
        addSubview(name)
        name.onHeightChange = { [weak self] in (self?.superview as? PaneTile)?.placeContent() }
        name.onCancel = { [weak self] in self?.dismiss() }
    }

    required init?(coder: NSCoder) { nil }

    func place(in body: NSRect) -> NSRect {
        let width = max(1, body.width - 28)
        let size = notice.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude))
        let height = ceil(size.height)
        let input = name.height(for: width)
        let (panel, rest) = body.divided(atDistance: height + input + 18, from: .minYEdge)
        frame = panel
        notice.frame = NSRect(x: 14, y: 4, width: width, height: height)
        let y = 8 + height
        name.frame = NSRect(x: 14, y: y, width: width, height: input)
        return rest
    }

    func present() {
        guard let editor, let session = editor.documentSession,
              let owner = editor.window?.windowController as? WorkspaceWindow else { return }
        session.privateForm = self
        owner.paneView.render(in: owner)
        name.focus()
    }

    func dismiss() {
        guard let editor, let session = editor.documentSession, session.privateForm === self else { return }
        let refocus = !name.cancellingOnBlur
        session.privateForm = nil
        let owner = editor.window?.windowController as? WorkspaceWindow
        if let owner { owner.paneView.render(in: owner) }
        if refocus, owner?.editor === editor { editor.window?.makeFirstResponder(editor) }
    }
}
