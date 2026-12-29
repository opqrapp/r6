import AppKit

final class PaneCompletedRows: NSView {
    private let message = NSTextField(labelWithString: "완료된 항목이 숨겨져 있습니다.")
    let toggle: PaneButton
    let showButton = WorkspaceButton(CompletedRowsCommands.showTitle)
    private(set) var scopeIsEmpty = false
    private let showRows: @MainActor () -> Void
    override var isFlipped: Bool { true }

    init(toggleRows: @escaping @MainActor () -> Void, showRows: @escaping @MainActor () -> Void) {
        self.showRows = showRows
        toggle = PaneButton("checkmark.circle", CompletedRowsCommands.toggle.title, action: toggleRows)
        super.init(frame: .zero)
        isHidden = true
        toggle.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        toggle.setAccessibilityRole(.checkBox)
        toggle.setAccessibilityValue(0)
        message.font = .r6Font(ofSize: 13)
        message.textColor = .secondaryLabelColor
        showButton.target = self
        showButton.action = #selector(showCompleted)
        addSubview(message)
        addSubview(showButton)
    }

    required init?(coder: NSCoder) { nil }

    func update(from editor: OutlineEditor) {
        let hides = editor.hidesCompletedRows
        let help = CompletedRowsCommands.title(hiding: hides)
        if toggle.toolTip != help {
            toggle.show(hides ? "checkmark.circle.fill" : "checkmark.circle", help)
            toggle.contentTintColor = hides ? .controlAccentColor : .secondaryLabelColor
            toggle.setAccessibilityLabel(CompletedRowsCommands.toggle.title)
            toggle.setAccessibilityValue(hides ? 1 : 0)
        }
        scopeIsEmpty = editor.completionScopeIsEmpty
        assert(!scopeIsEmpty || hides)
    }

    override func layout() {
        super.layout()
        let inset = OutlineEditor.horizontalInset
        let width = max(0, bounds.width - inset - 12)
        message.frame = CGRect(x: inset, y: 16, width: width, height: 20)
        showButton.frame = CGRect(x: inset, y: 42, width: min(width, ceil(showButton.fittingSize.width)), height: 28)
    }

    @objc private func showCompleted() { showRows() }
}

extension PaneTile {
    func refreshCompletedRows(in owner: WorkspaceWindow, editor: OutlineEditor) {
        let wasEmpty = completedRows.scopeIsEmpty
        completedRows.update(from: editor)
        refreshPath(in: owner)
        guard wasEmpty != completedRows.scopeIsEmpty else { return }
        let previous = window?.firstResponder
        placeContent()
        guard owner.editor === editor else { return }
        let responder = contentResponder(for: editor)
        window?.initialFirstResponder = responder
        if previous === editor || previous === completedRows.showButton {
            window?.makeFirstResponder(responder)
        }
    }

    func contentResponder(for editor: OutlineEditor) -> NSView? {
        let view: NSView = completedRows.scopeIsEmpty ? completedRows.showButton : editor
        return view.isHiddenOrHasHiddenAncestor ? nil : view
    }
}

extension WorkspaceWindow {
    private var completedRowsEditor: OutlineEditor? {
        guard !importing, window?.attachedSheet == nil, !panes.switching else { return nil }
        return editor
    }

    func validateCompletedRows(_ item: NSMenuItem) -> Bool {
        guard let editor = completedRowsEditor else { return false }
        item.title = CompletedRowsCommands.title(hiding: editor.hidesCompletedRows)
        return true
    }

    @objc func toggleCompletedRows(_ sender: Any?) {
        guard let editor = completedRowsEditor else { return }
        editor.setHidesCompletedRows(!editor.hidesCompletedRows)
    }
}

extension WorkspaceMenuCommand {
    static let toggleCompleted = Self(command: CompletedRowsCommands.toggle,
                                      action: #selector(WorkspaceWindow.toggleCompletedRows(_:))) {
        owner, item in owner.validateCompletedRows(item)
    }
}
