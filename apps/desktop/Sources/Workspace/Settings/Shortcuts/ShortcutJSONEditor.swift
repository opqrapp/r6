import AppKit

final class ShortcutJSONEditor: NSView, NSTextViewDelegate {
    let input: NSTextView
    let message = NSTextField(wrappingLabelWithString: "")
    let discard = WorkspaceButton("변경 버리기")
    private(set) var confirmingClose = false
    var onClose: (() -> Void)?
    var hasChanges: Bool { input.hasMarkedText() || !input.string.utf8.elementsEqual(expected.utf8) }
    override var isFlipped: Bool { true }

    private let center: DesktopCommandCenter
    private var expected: String
    private let scroll: AppScrollView
    private let help: AppScrollView
    private let title = NSTextField.r6Label("keybindings.json")
    private let back = WorkspaceButton("표로 돌아가기")
    private let helpButton = WorkspaceButton("when 도움말")
    private let saveButton = WorkspaceButton("저장  ⌘S")
    private let resume = WorkspaceButton("계속 편집")
    private let saveAndClose = WorkspaceButton("저장 후 닫기")
    private var finished = false

    init(center: DesktopCommandCenter) {
        let editor = ShortcutJSONInput(frame: .zero)
        let guide = NSTextView(frame: .zero)
        input = editor
        scroll = shortcutJSONScroll(editor, editable: true)
        help = shortcutJSONScroll(guide, editable: false)
        self.center = center
        expected = center.keybindingsJSON
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        setAccessibilityRole(.group)
        setAccessibilityLabel("단축키 JSON 편집")
        title.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        message.font = .r6Font(ofSize: 12)
        message.maximumNumberOfLines = 2
        message.lineBreakMode = .byTruncatingTail
        editor.string = expected
        editor.delegate = self
        editor.onCancel = { [weak self] in self?.escape() }
        editor.setAccessibilityLabel("keybindings.json")
        editor.setAccessibilityHelp("⌘S로 저장하고 Esc로 단축키 표에 돌아갑니다.")
        if let history = editor.undoManager {
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(self, selector: #selector(textDidChange(_:)), name: name, object: history)
            }
        }
        guide.string = shortcutJSONGuide
        guide.setAccessibilityLabel("단축키와 when 조건 작성 방법")
        help.isHidden = true
        for view in [title, scroll, help, message] { addSubview(view) }
        button(back, #selector(requestClose))
        button(helpButton, #selector(toggleHelp))
        button(saveButton, #selector(save))
        button(resume, #selector(continueEditing))
        button(discard, #selector(discardChanges))
        button(saveAndClose, #selector(confirmSave))
        updateStatus()
    }

    required init?(coder: NSCoder) { nil }

    private func button(_ button: WorkspaceButton, _ action: Selector) {
        button.font = .r6Font(ofSize: 12)
        button.target = self
        button.action = action
        button.refusesFirstResponder = true
        addSubview(button)
    }

    func focus() {
        window?.makeFirstResponder(input)
    }

    @objc private func toggleHelp() {
        guard !input.hasMarkedText() else { return }
        help.isHidden.toggle()
        helpButton.title = help.isHidden ? "when 도움말" : "도움말 닫기"
        helpButton.setAccessibilityExpanded(!help.isHidden)
        needsLayout = true
        needsDisplay = true
        focus()
    }

    func textDidChange(_ notification: Notification) {
        updateStatus()
    }

    private func updateStatus(_ text: String? = nil, error: Bool = false, confirming: Bool = false) {
        confirmingClose = confirming
        for button in [resume, discard, saveAndClose] { button.isHidden = !confirming }
        title.stringValue = hasChanges ? "keybindings.json •" : "keybindings.json"
        message.textColor = error ? .systemRed : .padoSecondary
        message.stringValue = text ?? "when 예시  editorTextFocus && !editorReadonly     ·     ⌘S로 저장하고 Esc로 돌아갑니다."
        message.toolTip = message.stringValue
        needsLayout = true
        if error || confirming {
            NSAccessibility.post(element: self, notification: .announcementRequested,
                                 userInfo: [.announcement: message.stringValue, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    @objc func save() { write(closing: false) }

    @objc private func confirmSave() {
        if confirmingClose { write(closing: true) }
    }

    private func write(closing: Bool) {
        guard !finished, !input.hasMarkedText() else { return }
        input.breakUndoCoalescing()
        if let error = center.replaceKeybindingsJSON(input.string, expected: expected) {
            let stale = !center.keybindingsJSON.utf8.elementsEqual(expected.utf8)
            let notice = "다른 창에서 단축키를 변경했습니다. 초안을 복사한 뒤 ‘표로 돌아가기’에서 변경을 버리고 JSON을 다시 여세요."
            updateStatus(stale ? notice : error, error: true)
            focus()
            return
        }
        expected = center.keybindingsJSON
        if closing {
            finish()
        } else {
            updateStatus("단축키를 저장했습니다. 표에서 단축키를 바꾸면 주석 없이 표준 JSON으로 다시 작성됩니다.")
            focus()
        }
    }

    @objc func requestClose() {
        guard !finished, !input.hasMarkedText() else { return }
        guard hasChanges else { finish(); return }
        updateStatus("저장하지 않은 변경이 있습니다.", confirming: true)
    }

    @objc private func discardChanges() {
        guard confirmingClose, !input.hasMarkedText() else { return }
        finish()
    }

    @objc private func continueEditing() {
        updateStatus()
        focus()
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onClose?()
    }

    private func escape() {
        guard !input.hasMarkedText() else { return }
        if confirmingClose { continueEditing() }
        else if !help.isHidden { toggleHelp() }
        else { requestClose() }
    }

    func handle(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, event.type == .keyDown, !finished else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags.isEmpty, event.keyCode == 53 {
            if input.hasMarkedText() { return false }
            if !event.isARepeat { escape() }
            return true
        }
        guard flags.contains(.command) else { return false }
        let key = CommandStroke(event: event)?.key
        if flags == .command && (key == "s" || key == "w") {
            if !event.isARepeat && !input.hasMarkedText() {
                if key == "s" { save() } else { requestClose() }
            }
            return true
        }
        if key == "z", flags == .command || flags == [.command, .shift] {
            if window.firstResponder === input, !input.hasMarkedText() {
                input.breakUndoCoalescing()
                if flags.contains(.shift) { input.undoManager?.redo() }
                else { input.undoManager?.undo() }
            }
            return true
        }
        // Keep document actions out of the JSON buffer and preserve native text editing.
        if [51, 117, 123, 124, 125, 126].contains(event.keyCode) { return false }
        if flags == .command, let key, ["a", "c", "x", "v", "q", "m", "h"].contains(key) { return false }
        if flags == [.command, .option], key == "h" { return false }
        return key != "`"
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        back.frame = NSRect(x: 12, y: 8, width: 122, height: 30)
        title.frame = NSRect(x: 144, y: 15, width: max(0, width - 382), height: 20)
        helpButton.frame = NSRect(x: width - 229, y: 8, width: 116, height: 30)
        saveButton.frame = NSRect(x: width - 106, y: 8, width: 94, height: 30)
        let foot = bounds.height - 48
        let guideHeight = help.isHidden ? 0 : min(156, max(74, floor(bounds.height * 0.3)))
        let inner = max(0, width - 32)
        scroll.frame = NSRect(x: 16, y: 46, width: inner, height: max(0, foot - 46 - guideHeight))
        input.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        help.frame = NSRect(x: 16, y: scroll.frame.maxY, width: inner, height: guideHeight)
        message.frame = NSRect(x: 18, y: foot + (confirmingClose ? 15 : 8),
                               width: max(0, inner - (confirmingClose ? 322 : 4)), height: confirmingClose ? 22 : 36)
        resume.frame = NSRect(x: width - 322, y: foot + 8, width: 94, height: 30)
        discard.frame = NSRect(x: width - 228, y: foot + 8, width: 106, height: 30)
        saveAndClose.frame = NSRect(x: width - 122, y: foot + 8, width: 110, height: 30)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.padoPaper.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        let box = NSBezierPath(roundedRect: scroll.frame, xRadius: 6, yRadius: 6)
        NSColor.padoPopover.setFill()
        box.fill()
        NSColor.padoSeparator.setStroke()
        box.stroke()
    }
}
