import AppKit

/// A click on the match link must not blur the recorder before AppKit sends its action.
private final class ShortcutMatchLink: WorkspaceButton {
    override var acceptsFirstResponder: Bool { false }
}

final class ShortcutOverlay: NSView, NSTextFieldDelegate {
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
    let existing: WorkspaceButton = ShortcutMatchLink()
    private(set) var proposed: CommandShortcut?
    var onClose: (() -> Void)?
    var onShowMatches: ((CommandShortcut) -> Void)?

    private let command: DesktopCommand
    private let center: DesktopCommandCenter
    private let title = NSTextField.r6Label("")
    private let hint = NSTextField.r6Label("원하는 키 조합을 누른 뒤 Return을 누르세요.")
    private let input = NSTextField.r6Label("")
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
        autoresizingMask = [.width, .height]
        setAccessibilityRole(.group)
        let action = adding || command.shortcut == nil ? "단축키 추가" : "단축키 변경"
        setAccessibilityLabel(action)
        title.stringValue = command.title + "  ·  " + action
        condition.stringValue = adding ? "" : command.when
        condition.delegate = self
        condition.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        condition.toolTip = "적용 조건을 입력하세요. 예시  editorTextFocus && !editorReadonly"
        condition.setAccessibilityLabel("when 적용 조건")
        condition.setAccessibilityHelp("⇧Tab으로 키 입력과 적용 조건 사이를 이동합니다.")
        whenLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        whenLabel.textColor = .padoSecondary
        title.font = .r6Font(ofSize: 14, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        hint.font = .r6Font(ofSize: 13)
        input.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        input.lineBreakMode = .byTruncatingMiddle
        caps.alignment = .center
        message.font = .r6Font(ofSize: 12)
        for label in [title, hint, input, message] { label.alignment = .center }
        existing.isBordered = false
        existing.target = self
        existing.action = #selector(showMatches)
        recorder.setAccessibilityElement(true)
        recorder.setAccessibilityRole(.textField)
        recorder.setAccessibilityLabel("\(command.title) 단축키 입력")
        recorder.onCapture = { [weak self] shortcut in self?.capture(shortcut) }
        recorder.onAccept = { [weak self] in self?.submit() }
        recorder.onEscape = { [weak self] in self?.escape() }
        recorder.onBlur = { [weak self] in
            guard let self, condition.currentEditor() == nil else { return }
            finish()
        }
        for view in [title, hint, input, caps, existing, message, recorder, whenLabel, condition] { addSubview(view) }
        clear()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: DesktopCommandCenter.didChange, object: center)
    }

    required init?(coder: NSCoder) { nil }

    private func clear() {
        attempted = false
        proposed = nil
        recorder.clear()
        input.stringValue = ""
        recorder.setAccessibilityValue("")
        caps.show(nil)
        existing.isHidden = true
        if adding { show("기존 단축키도 유지됩니다.    ·    Esc로 취소", error: false); return }
        let current = command.shortcut?.label ?? "지정 안 됨"
        show("현재 단축키  \(current)    ·    Esc로 취소", error: false)
    }

    private func capture(_ shortcut: CommandShortcut?) {
        attempted = true
        proposed = shortcut
        input.stringValue = shortcut?.settingsLabel ?? ""
        recorder.setAccessibilityValue(input.stringValue)
        caps.show(shortcut)
        refresh()
    }

    private func matches(for shortcut: CommandShortcut) -> (key: CommandShortcut, first: DesktopCommand, count: Int)? {
        let matches = center.editorCommands.filter { $0.shortcut?.conflicts(with: shortcut) == true }
        guard let first = matches.first, let assigned = first.shortcut else { return nil }
        // One key can match several chords. A chord can also be blocked by a single assigned prefix.
        return (shortcut.second == nil ? shortcut : assigned, first, matches.count)
    }

    private func validationError(for shortcut: CommandShortcut) -> String? {
        guard center.editorCommands.contains(command) else {
            return "다른 창에서 단축키가 바뀌었습니다. 취소하고 다시 시도하세요."
        }
        return center.change(command, shortcut: shortcut, when: when, adding: adding, preview: true)
    }

    @objc private func refresh() {
        guard !finished, !saving, attempted, !composing else { return }
        existing.isHidden = true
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
        if let error = validationError(for: proposed) {
            show(error, error: true)
        } else {
            show("Return으로 저장    ·    Esc로 다시 입력", error: false)
        }
    }

    private func show(_ text: String, error: Bool) {
        message.textColor = error ? .systemRed : .padoSecondary
        message.stringValue = text
        message.toolTip = text
        needsLayout = true
        recorder.setAccessibilityHelp(text)
        if error {
            NSAccessibility.post(element: recorder, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    private func submit() {
        guard !finished, !composing, window?.isKeyWindow == true,
              window?.firstResponder === recorder || condition.currentEditor() != nil else { return }
        guard attempted else { finish(); return }
        guard let proposed else { return }
        // A successful write synchronously publishes didChange; it is our own edit.
        saving = true
        defer { saving = false }
        let predicate = when
        if let error = center.change(command, shortcut: proposed, when: predicate, adding: adding) {
            show(error, error: true)
            return
        }
        saved = center.editorCommands.first { $0.id == command.id && $0.shortcut == proposed && $0.when == predicate }
        finish()
    }

    func controlTextDidChange(_ notification: Notification) {
        if !composing { refresh() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy action: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch action {
        case #selector(NSResponder.insertNewline(_:)):
            if attempted { submit() } else { window?.makeFirstResponder(recorder) }
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            window?.makeFirstResponder(recorder)
        case #selector(NSResponder.cancelOperation(_:)): cancel()
        default: return false
        }
        return true
    }

    private func escape() {
        if attempted { clear() } else { finish() }
    }

    @objc private func showMatches() {
        guard !composing, let proposed, let match = matches(for: proposed) else { refresh(); return }
        finish(search: match.key)
    }

    func cancel() { finish() }

    private func finish(search: CommandShortcut? = nil) {
        guard !finished, !composing else { return }
        finished = true
        recorder.onBlur = nil
        if let search { onShowMatches?(search) } else { onClose?() }
    }

    override func mouseDown(with event: NSEvent) {
        if !card.contains(convert(event.locationInWindow, from: nil)) { finish() }
    }

    private var card: NSRect {
        let width = min(484, max(0, bounds.width - 32))
        return NSRect(x: floor(bounds.midX - width / 2), y: floor(bounds.midY - 117), width: width, height: 234)
    }

    override func layout() {
        super.layout()
        let frame = card.insetBy(dx: 14, dy: 0)
        func line(_ y: CGFloat, _ height: CGFloat) -> NSRect {
            NSRect(x: frame.minX, y: frame.minY + y, width: frame.width, height: height)
        }
        title.frame = line(12, 20)
        hint.frame = line(36, 20)
        recorder.frame = line(62, 30)
        input.frame = line(69, 18).insetBy(dx: 6, dy: 0)
        caps.frame = line(100, 22)
        let field = line(128, 25)
        whenLabel.frame = NSRect(x: field.minX + 3, y: field.minY + 4, width: 41, height: 18)
        condition.frame = field.divided(atDistance: 46, from: .minXEdge).remainder
        existing.frame = line(158, 21)
        message.frame = line(existing.isHidden ? 169 : 182, 44)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.12).setFill()
        bounds.fill()
        let shape = NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 16
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.shadowColor = .black.withAlphaComponent(0.22)
        shadow.set()
        NSColor.padoPopover.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.padoSeparator.setStroke()
        shape.stroke()
        let field = NSBezierPath(roundedRect: recorder.frame, xRadius: 4, yRadius: 4)
        NSColor.padoPaper.setFill()
        field.fill()
        (condition.currentEditor() == nil ? NSColor.controlAccentColor : .padoSeparator).setStroke()
        field.stroke()
    }
}
