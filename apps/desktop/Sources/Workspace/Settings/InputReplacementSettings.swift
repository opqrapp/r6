import AppKit

final class InputReplacementSettings: NSView, NSTextFieldDelegate {
    typealias Draft = (original: InputReplacements, edits: InputReplacements)

    private let original: InputReplacements
    private var finished = false
    var onClose: (() -> Void)?
    let toggle = WorkspaceButton(checkboxWithTitle: "본문에서 입력 치환 사용", target: nil, action: nil)
    let add = WorkspaceButton("규칙 추가")
    let reset = WorkspaceButton("기본 규칙 복원")
    let cancel = WorkspaceButton("취소")
    let save = WorkspaceButton("저장")
    let message = NSTextField(wrappingLabelWithString: "")
    private let list = RuleList()
    private(set) var rows: [Row] = []

    override var isFlipped: Bool { true }

    init(draft: Draft?) {
        original = draft?.original ?? AppSettings.inputReplacements
        let settings = draft?.edits ?? original
        super.init(frame: NSRect(x: 0, y: 0, width: 364, height: 320))
        toggle.state = settings.enabled ? .on : .off
        toggle.font = .r6Font()
        toggle.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 22)
        addSubview(toggle)
        message.frame = NSRect(x: 0, y: 27, width: bounds.width, height: 36)
        message.font = .r6Font(ofSize: 12)
        addSubview(message)
        for (title, x) in [("입력", 10), ("결과", 184), ("사용", 269)] {
            let label = NSTextField.r6Label(title)
            label.font = .r6Font(ofSize: 12, weight: .semibold)
            label.frame = NSRect(x: CGFloat(x), y: 70, width: 60, height: 17)
            addSubview(label)
        }

        let scroll = AppScrollView(frame: NSRect(x: 0, y: 89, width: bounds.width, height: 192))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        addSubview(scroll)
        func button(_ button: NSButton, _ action: Selector, x: CGFloat, width: CGFloat) {
            button.target = self
            button.action = action
            button.frame = NSRect(x: x, y: 290, width: width, height: 30)
            addSubview(button)
        }
        button(add, #selector(addRule), x: -5, width: 88)
        button(reset, #selector(resetRules), x: 83, width: 118)
        button(cancel, #selector(cancelOperation(_:)), x: 229, width: 70)
        button(save, #selector(submit), x: 299, width: 70)
        load(settings.rules)
    }

    required init?(coder: NSCoder) { nil }

    private var edits: InputReplacements {
        InputReplacements(enabled: toggle.state == .on, rules: rows.compactMap { $0.emptyDraft ? nil : $0.rule })
    }

    var draft: Draft? {
        guard !finished else { return nil }
        let value = edits
        return value == original ? nil : (original, value)
    }

    private func load(_ rules: [InputReplacements.Rule]) {
        rows = rules.enumerated().map { index, rule in
            let preset = InputReplacements.defaults.indices.contains(index)
                && InputReplacements.defaults[index].from == rule.from
            return Row(rule, preset: preset, owner: self)
        }
        list.subviews = rows
        arrange()
    }

    private func arrange() {
        assert(rows.count <= InputReplacements.maxRules)
        showTip()
        add.isEnabled = rows.count < InputReplacements.maxRules
        list.frame.size = NSSize(width: 344, height: CGFloat(rows.count) * 32)
        for (index, row) in rows.enumerated() {
            row.frame.origin.y = CGFloat(index) * 32
            let number = String(index + 1)
            row.from.setAccessibilityLabel("입력 " + number)
            row.to.setAccessibilityLabel("결과 " + number)
            row.toggle.setAccessibilityLabel("규칙 " + number + " 사용")
            row.remove.setAccessibilityLabel("규칙 " + number + " 삭제")
        }
    }

    @objc private func addRule() {
        guard rows.count < InputReplacements.maxRules else { return }
        let row = Row(.init(from: "", to: ""), preset: false, owner: self)
        row.isNew = true
        list.addSubview(row)
        rows.append(row)
        arrange()
        row.scrollToVisible(row.bounds)
        window?.makeFirstResponder(row.from)
    }

    @objc private func removeRule(_ sender: NSButton) {
        guard let row = sender.superview as? Row, row.from.isEditable,
              let index = rows.firstIndex(of: row) else { return }
        rows.remove(at: index).removeFromSuperview()
        arrange()
    }

    @objc private func resetRules() {
        load(InputReplacements.defaults)
    }

    private func showTip() {
        message.textColor = .secondaryLabelColor
        message.stringValue = "두 글자 이상을 직접 입력하면 한 글자로 바뀝니다.\n치환 직후 Backspace를 누르면 원문으로 돌아갑니다."
    }

    private func showError(_ text: String) {
        message.textColor = .systemRed
        message.stringValue = text
    }

    private var composing: Bool { (window?.firstResponder as? NSTextView)?.hasMarkedText() == true }

    @objc private func submit() {
        guard !composing else { return }
        let value = edits
        if let message = value.validationError {
            showError(message)
            return
        }
        guard original == AppSettings.inputReplacements else {
            showError("다른 창에서 규칙을 변경했습니다. 취소한 뒤 다시 열어 주세요.")
            return
        }
        AppSettings.inputReplacements = value
        cancelOperation(nil)
    }

    override func cancelOperation(_ sender: Any?) {
        guard !composing else { return }
        finished = true
        onClose?()
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        guard let editor = (obj.object as? NSTextField)?.currentEditor() as? NSTextView else { return }
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
    }

    func controlTextDidChange(_ obj: Notification) {
        showTip()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let row = (obj.object as? NSTextField)?.superview as? Row, row.emptyDraft else { return }
        // Let Tab move to the other field in the same row before checking focus.
        DispatchQueue.main.async { [weak self, weak row] in
            guard let row, row.emptyDraft, row.from.currentEditor() == nil, row.to.currentEditor() == nil else { return }
            self?.removeRule(row.remove)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(insertNewline(_:)): submit()
        case #selector(cancelOperation(_:)): cancelOperation(nil)
        default: return false
        }
        return true
    }

    private final class RuleList: NSView {
        override var isFlipped: Bool { true }
    }

    final class Row: NSView {
        let from: InlineTextField
        let to: InlineTextField
        let toggle = WorkspaceButton(checkboxWithTitle: "", target: nil, action: nil)
        let remove = ExplorerHeader.makeButton()
        var isNew = false

        init(_ rule: InputReplacements.Rule, preset: Bool, owner: InputReplacementSettings) {
            from = InlineTextField(placeholder: "입력", value: rule.from)
            to = InlineTextField(placeholder: "결과", value: rule.to)
            super.init(frame: NSRect(x: 0, y: 0, width: 344, height: 32))
            from.frame = NSRect(x: 4, y: 4, width: 164, height: 24)
            from.delegate = owner
            from.isEditable = !preset
            to.frame = NSRect(x: 178, y: 4, width: 72, height: 24)
            to.delegate = owner
            toggle.state = rule.enabled ? .on : .off
            toggle.frame = NSRect(x: 272, y: 5, width: 22, height: 22)
            remove.frame = NSRect(x: 306, y: 3, width: 28, height: 26)
            remove.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
            remove.toolTip = "규칙 삭제"
            remove.target = owner
            remove.action = #selector(InputReplacementSettings.removeRule(_:))
            remove.isHidden = preset
            for view in [from, to, toggle, remove] { addSubview(view) }
        }

        required init?(coder: NSCoder) { nil }

        var rule: InputReplacements.Rule {
            .init(from: from.currentEditor()?.string ?? from.stringValue,
                  to: to.currentEditor()?.string ?? to.stringValue, enabled: toggle.state == .on)
        }

        var emptyDraft: Bool { isNew && rule.from.isEmpty && rule.to.isEmpty }
    }
}
