import AppKit

// An input method can commit a syllable and forward Return in the same key event.
final class QuickMoveEditor: NSTextView {
    private var composingAtKeyDown = false
    weak var field: QuickMoveField?

    override func keyDown(with event: NSEvent) {
        composingAtKeyDown = hasMarkedText()
        defer { composingAtKeyDown = false }
        super.keyDown(with: event)
        if composingAtKeyDown && !hasMarkedText() { field?.find?.queryChanged() }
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
    weak var find: FindPanel?
    lazy var input: QuickMoveEditor = {
        let view = QuickMoveEditor(frame: .zero)
        view.isFieldEditor = true
        view.field = self
        return view
    }()

    init() {
        super.init(frame: .zero)
        placeholderString = "모든 워크스페이스에서 찾기"
        font = .systemFont(ofSize: 13)
        toolTip = "찾기 (⌘K)"
        setAccessibilityLabel("모든 워크스페이스에서 찾기")
        delegate = self
    }

    required init?(coder: NSCoder) { nil }

    func controlTextDidChange(_ obj: Notification) {
        find?.queryChanged()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard let find, !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.moveDown(_:)): find.step(1)
        case #selector(NSResponder.moveUp(_:)): find.step(-1)
        case #selector(NSResponder.insertNewline(_:)): find.activate()
        case #selector(NSResponder.cancelOperation(_:)): find.panel?.cancel()
        default: return false
        }
        return true
    }
}
