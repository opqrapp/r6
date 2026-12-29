import AppKit

final class ShortcutBindingEditor: NSView, NSTextFieldDelegate {
    let condition = InlineTextField(placeholder: "항상 적용")
    private let whenLabel = NSTextField.r6Label("when")
    private let adding: Bool
    private(set) var saved: DesktopCommand?
    var composing: Bool { (condition.currentEditor() as? NSTextView)?.hasMarkedText() == true }
    private var when: String {
        (condition.currentEditor()?.string ?? condition.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    let recorder = ShortcutRecorder(frame: .zero)
    let message = NSTextField(wrappingLabelWithString: "")
    let existing = WorkspaceButton()
    let resumeButton = WorkspaceButton("다시 기록")
    let cancelButton = WorkspaceButton("취소")
    let saveButton = WorkspaceButton("저장")
    private(set) var proposed: CommandShortcut?
    var onClose: (() -> Void)?
    var onShowMatches: ((CommandShortcut) -> Void)?

    private let command: DesktopCommand
    private let center: DesktopCommandCenter
    private let title = NSTextField.r6Label("")
    private let name = NSTextField.r6Label("")
    private let current = NSTextField.r6Label("")
    private let keyLabel = NSTextField.r6Label("새 단축키")
    private let placeholder = NSTextField.r6Label("원하는 키 조합을 누르세요.")
    private let caps = ShortcutKeycaps(frame: .zero)
    private var attempted = false
    private var saving = false
    private var finished = false
    override var isFlipped: Bool { true }

    init(command: DesktopCommand, center: DesktopCommandCenter, adding: Bool = false) {
        self.adding = adding
        self.command = command
        self.center = center
        super.init(frame: .zero)
        setAccessibilityRole(.group)
        let action = adding || command.shortcut == nil ? "단축키 추가" : "단축키 변경"
        setAccessibilityLabel(action)
        title.stringValue = action
        title.font = .r6Font(ofSize: 17, weight: .semibold)
        name.stringValue = command.shortcutTitle
        name.font = .r6Font(ofSize: 16, weight: .semibold)
        let key = command.shortcut?.label ?? "지정 안 됨"
        let rule = command.when.isEmpty ? "항상" : command.when
        current.stringValue = "현재 단축키  \(key)   ·   적용 조건  \(rule)"
        if adding { current.stringValue = "기존 키를 유지하고 새 키를 추가합니다.   " + current.stringValue }
        current.textColor = .secondaryLabelColor
        for label in [name, current] {
            label.lineBreakMode = .byTruncatingTail
            label.toolTip = label.stringValue
        }
        placeholder.textColor = .placeholderTextColor
        condition.stringValue = adding ? "" : command.when
        condition.delegate = self
        condition.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        condition.toolTip = "적용 조건을 입력하세요. 예시  editorTextFocus && !editorReadonly"
        condition.setAccessibilityLabel("when 적용 조건")
        condition.setAccessibilityHelp("⇧Tab으로 키 입력과 적용 조건 사이를 이동합니다.")
        whenLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        whenLabel.textColor = .padoSecondary
        message.font = .r6Font(ofSize: 12)
        existing.action = #selector(showMatches)
        cancelButton.action = #selector(cancel)
        saveButton.action = #selector(submit)
        resumeButton.action = #selector(resume)
        resumeButton.isHidden = true
        for button in [cancelButton, saveButton, resumeButton, existing] {
            button.target = self
            button.bezelStyle = .rounded
            button.refusesFirstResponder = button !== resumeButton
        }
        existing.isBordered = false
        existing.alignment = .left
        recorder.setAccessibilityElement(true)
        recorder.setAccessibilityRole(.textField)
        recorder.setAccessibilityLabel("\(command.title) 단축키 입력")
        recorder.onCapture = { [weak self] shortcut in self?.updateCandidate(shortcut) }
        recorder.onAccept = { [weak self] in self?.submit() }
        recorder.onEscape = { [weak self] in self?.escape() }
        recorder.onBlur = { [weak self] in self?.pause() }
        for view in [title, name, current, keyLabel, placeholder, caps, existing, message, recorder,
                     whenLabel, condition, resumeButton, cancelButton, saveButton] {
            addSubview(view)
        }
        refresh()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: DesktopCommandCenter.didChange, object: center)
    }

    required init?(coder: NSCoder) { nil }

    private func pause() {
        // Resigning the key window pauses capture. Moving to the condition field only changes focus.
        guard !finished, let window, window.firstResponder === recorder else { return }
        window.makeFirstResponder(nil)
        recorder.isHidden = true
        refresh()
    }

    @objc private func resume() {
        guard !finished, !composing, let window, window.isKeyWindow else { return }
        recorder.isHidden = false
        if !window.makeFirstResponder(recorder) { recorder.isHidden = true }
        refresh()
    }

    private func updateCandidate(_ shortcut: CommandShortcut?, attempted: Bool = true) {
        assert(attempted || shortcut == nil)
        self.attempted = attempted
        proposed = shortcut
        placeholder.isHidden = shortcut != nil
        recorder.setAccessibilityValue(shortcut?.settingsLabel ?? "")
        caps.show(shortcut)
        refresh()
    }

    private func matches(for shortcut: CommandShortcut) -> (key: CommandShortcut, first: DesktopCommand, count: Int)? {
        let matches = center.editorCommands.filter { $0.shortcut?.conflicts(with: shortcut) == true }
        guard let first = matches.first, let assigned = first.shortcut else { return nil }
        // One key can match several chords. A chord can also be blocked by a single assigned prefix.
        return (shortcut.second == nil ? shortcut : assigned, first, matches.count)
    }

    @objc private func refresh() {
        guard !finished, !saving, !composing else { return }
        existing.isHidden = true
        saveButton.isEnabled = false
        resumeButton.isHidden = true
        guard center.editorCommands.contains(command) else {
            show("다른 창에서 이 규칙을 바꿨습니다. 취소하고 새 규칙을 확인하세요.", error: true)
            return
        }
        if recorder.isHidden {
            resumeButton.isHidden = false
            show("다른 창으로 이동해 키 기록을 멈췄습니다.", error: false)
            return
        }
        guard attempted else {
            show("두 단계 단축키는 키 조합을 두 번 연속 누르세요.    ·    Esc로 취소", error: false)
            return
        }
        guard let proposed else {
            show("기록할 수 없는 키입니다. 다른 키를 눌러 주세요.", error: true)
            return
        }
        if let match = matches(for: proposed) {
            let prefix = match.key.second == nil && match.first.shortcut?.second != nil
            let text = prefix ? "첫 키가 ‘\(match.key.label)’인 명령 \(match.count)개 보기"
                              : "‘\(match.key.label)’ 단축키를 사용하는 명령 \(match.count)개 보기"
            existing.attributedTitle = NSAttributedString(string: text, attributes: [
                .foregroundColor: NSColor.linkColor, .font: NSFont.r6Font(ofSize: 12),
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ])
            existing.toolTip = match.count == 1 ? match.first.title : text
            existing.setAccessibilityLabel(text)
            existing.isHidden = false
        }
        if let error = center.change(command, shortcut: proposed, when: when, adding: adding, preview: true) {
            show(error, error: true)
        } else {
            saveButton.isEnabled = true
            show("Return으로 저장    ·    Esc로 입력한 키 지우기", error: false)
        }
    }

    private func show(_ text: String, error: Bool) {
        message.textColor = error ? .systemRed : .padoSecondary
        message.stringValue = text
        message.toolTip = text
        needsLayout = true
        needsDisplay = true
        recorder.setAccessibilityHelp(text)
        if error {
            NSAccessibility.post(element: self, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    @objc private func submit() {
        guard !finished, !composing, !recorder.isHidden, !saving, window?.isKeyWindow == true,
              let proposed else { return }
        // A successful write synchronously publishes didChange; it is our own edit.
        saving = true
        defer { saving = false }
        let predicate = when
        if let error = center.change(command, shortcut: proposed, when: predicate, adding: adding) {
            saveButton.isEnabled = false
            show(error, error: true)
            return
        }
        saved = center.editorCommands.first { $0.id == command.id && $0.shortcut == proposed && $0.when == predicate }
        finish()
    }

    func controlTextDidChange(_ notification: Notification) { refresh() }
    func controlTextDidBeginEditing(_ notification: Notification) { needsDisplay = true }
    func controlTextDidEndEditing(_ notification: Notification) { needsDisplay = true }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy action: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch action {
        case #selector(NSResponder.insertNewline(_:)):
            if attempted { submit() } else if !recorder.isHidden { window?.makeFirstResponder(recorder) }
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            guard !recorder.isHidden else { return false }
            window?.makeFirstResponder(recorder)
        case #selector(NSResponder.cancelOperation(_:)): cancel()
        default: return false
        }
        return true
    }

    private func escape() {
        if attempted { updateCandidate(nil, attempted: false) } else { finish() }
    }

    @objc private func showMatches() {
        guard !composing, let proposed, let match = matches(for: proposed) else { refresh(); return }
        finish(search: match.key)
    }

    @objc func cancel() { finish() }

    private func finish(search: CommandShortcut? = nil) {
        guard !finished, !composing else { return }
        finished = true
        recorder.onBlur = nil
        if let search { onShowMatches?(search) } else { onClose?() }
    }

    override func layout() {
        super.layout()
        // Distribute extra height across the five gaps and the space around the form.
        let gap = min(12, max(0, floor((bounds.height - 310) / 10)))
        let y = floor(bounds.midY - (202 + gap * 5) / 2)
        let x = max(32, floor(bounds.midX - 330))
        let width = max(0, bounds.width - x * 2)
        let fieldWidth = max(0, width - 84)
        title.frame = NSRect(x: 20, y: 17, width: width, height: 24)
        name.frame = NSRect(x: x, y: y, width: width, height: 22)
        current.frame = NSRect(x: x, y: y + 25 + gap, width: width, height: 19)

        let field = NSRect(x: x + 84, y: y + 54 + gap * 2, width: fieldWidth, height: 36 + gap)
        recorder.frame = field
        keyLabel.frame = NSRect(x: x, y: field.midY - 10, width: 78, height: 20)
        resumeButton.frame = NSRect(x: field.maxX - 98, y: field.midY - 15, width: 94, height: 30)
        let room = resumeButton.isHidden ? fieldWidth : fieldWidth - 98
        caps.frame = NSRect(x: field.minX + 12, y: field.midY - 11, width: max(0, room - 24), height: 22)
        placeholder.frame = caps.frame
        let row = NSRect(x: field.minX, y: field.maxY + 10 + gap, width: fieldWidth, height: 28)
        condition.frame = row
        whenLabel.frame = NSRect(x: x, y: row.midY - 10, width: 78, height: 20)
        message.frame = NSRect(x: row.minX, y: row.maxY + 8 + gap, width: fieldWidth, height: 36)
        existing.frame = NSRect(x: row.minX, y: message.frame.maxY, width: fieldWidth, height: 21)
        saveButton.frame = NSRect(x: bounds.maxX - 108, y: bounds.maxY - 46, width: 88, height: 30)
        cancelButton.frame = saveButton.frame.offsetBy(dx: -96, dy: 0)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        for y in [46, bounds.maxY - 58] {
            NSRect(x: 20, y: y, width: max(0, bounds.width - 40), height: 1).fill()
        }
        let focused = !recorder.isHidden && window?.firstResponder === recorder
        let field = NSBezierPath(roundedRect: recorder.frame, xRadius: 7, yRadius: 7)
        NSColor.textBackgroundColor.setFill()
        field.fill()
        (focused ? NSColor.controlAccentColor : .separatorColor).setStroke()
        field.lineWidth = focused ? 2 : 1
        field.stroke()
    }
}
