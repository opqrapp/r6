import AppKit

// An input method can commit a syllable and forward Return in the same key event.
final class QuickMoveEditor: NSTextView {
    private var composingAtKeyDown = false

    override func keyDown(with event: NSEvent) {
        composingAtKeyDown = hasMarkedText()
        defer { composingAtKeyDown = false }
        super.keyDown(with: event)
    }

    override func doCommand(by selector: Selector) {
        if composingAtKeyDown {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                if hasMarkedText() { unmarkText() }
                return
            case #selector(NSResponder.cancelOperation(_:)):
                if hasMarkedText() { insertText("", replacementRange: markedRange()) }
                return
            default: break
            }
        }
        super.doCommand(by: selector)
    }
}

extension WorkspaceWindow {
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        guard client as? QuickMoveField === panel.search else { return nil }
        return panel.search.input
    }
}

final class QuickMoveField: NSSearchField, NSSearchFieldDelegate {
    weak var panel: NavigationSidebar?
    lazy var input: QuickMoveEditor = {
        let view = QuickMoveEditor(frame: .zero)
        view.isFieldEditor = true
        return view
    }()

    init() {
        super.init(frame: .zero)
        placeholderString = "문서 또는 바로가기 검색"
        font = .systemFont(ofSize: 13)
        toolTip = "빠른 이동 (⌘K)"
        setAccessibilityLabel("문서와 고정한 가지로 빠른 이동")
        delegate = self
    }

    required init?(coder: NSCoder) { nil }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { panel?.beginSearch() }
        return accepted
    }

    func controlTextDidChange(_ obj: Notification) {
        panel?.beginSearch()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        // A click in the results must resolve the clicked row before dismissing the list.
        Task { @MainActor [weak self] in
            guard let self, let panel, panel.isSearching, currentEditor() == nil,
                  window?.firstResponder !== panel.list else { return }
            panel.endSearch()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard let panel, !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.moveDown(_:)): panel.list.step(1)
        case #selector(NSResponder.moveUp(_:)): panel.list.step(-1)
        case #selector(NSResponder.insertNewline(_:)): panel.list.activate(panel.list.selectedRow)
        case #selector(NSResponder.cancelOperation(_:)): panel.cancel()
        default: return false
        }
        return true
    }
}
