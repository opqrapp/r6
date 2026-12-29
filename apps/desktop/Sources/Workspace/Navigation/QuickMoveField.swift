import AppKit

// An input method can commit a syllable and forward a command in the same key event.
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
            case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
                if field != nil { return }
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

// Keep the field editor and the clear button in separate, non-overlapping views.
final class QuickMoveBar: NSView {
    let search = QuickMoveField()

    init() {
        super.init(frame: .zero)
        addSubview(search)
        addSubview(search.clearButton)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let (button, content) = bounds.divided(atDistance: FindLayout.button, from: .maxXEdge)
        search.clearButton.frame = button
        let text = content.divided(atDistance: 6, from: .minXEdge).remainder
        let height = min(text.height, 2 * ceil(search.intrinsicContentSize.height / 2))
        search.frame = NSRect(x: text.minX, y: text.midY - height / 2, width: text.width, height: height)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(search)
    }

    static func shape(in rect: NSRect) -> NSBezierPath {
        NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = Self.shape(in: bounds)
        NSColor.padoPaper.setFill()
        shape.fill()
        NSColor.padoSeparator.setStroke()
        shape.stroke()
    }
}

final class QuickMoveField: NSTextField, NSTextFieldDelegate {
    let clearButton = ExplorerHeader.makeButton()
    override var stringValue: String {
        didSet { clearButton.isHidden = stringValue.isEmpty }
    }
    weak var find: FindPanel?
    lazy var input: QuickMoveEditor = {
        let view = QuickMoveEditor(frame: .zero)
        view.isFieldEditor = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.field = self
        return view
    }()

    init() {
        super.init(frame: .zero)
        isEditable = true
        isSelectable = true
        isBezeled = false
        isBordered = false
        drawsBackground = false
        focusRingType = .exterior
        font = .r6Font(ofSize: 13)
        alignment = .left
        usesSingleLineMode = true
        cell?.wraps = false
        cell?.isScrollable = true
        updateShortcut()
        NotificationCenter.default.addObserver(self, selector: #selector(updateShortcut),
                                               name: DesktopCommandCenter.didChange, object: DesktopCommandCenter.shared)
        setAccessibilityLabel("찾기")
        delegate = self

        clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)
        clearButton.symbolConfiguration = .init(pointSize: 13, weight: .regular)
        clearButton.toolTip = "검색어 지우기"
        clearButton.setAccessibilityLabel(clearButton.toolTip)
        clearButton.target = self
        clearButton.action = #selector(clearQuery)
        clearButton.isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    override var focusRingMaskBounds: NSRect {
        guard let superview else { return bounds }
        return convert(superview.bounds, from: superview)
    }

    override func drawFocusRingMask() {
        QuickMoveBar.shape(in: focusRingMaskBounds).fill()
    }

    @objc private func updateShortcut() {
        toolTip = FindCommands.open.current.toolTip
    }

    @objc private func clearQuery() {
        if let editor = currentEditor() as? NSTextView {
            if editor.hasMarkedText() { editor.unmarkText() }
            editor.insertText("", replacementRange: NSRange(0..<editor.string.utf16.count))
        } else {
            stringValue = ""
            find?.queryChanged()
        }
        if currentEditor() == nil { window?.makeFirstResponder(self) }
    }

    func controlTextDidChange(_ obj: Notification) {
        clearButton.isHidden = (currentEditor()?.string ?? stringValue).isEmpty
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
