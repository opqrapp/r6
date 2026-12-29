import AppKit

final class ShortcutToolbar: NSView, NSTextFieldDelegate {
    let search = InlineTextField(placeholder: "단축키 검색")
    let recorder = ShortcutRecorder(frame: .zero)
    let record = ExplorerHeader.makeButton()
    let sort = ExplorerHeader.makeButton()
    private let clear = ExplorerHeader.makeButton()
    private let more = ExplorerHeader.makeButton()
    var onChange: (() -> Void)?
    var onRecordingChanged: (() -> Void)?
    var onResults: (() -> Void)?
    var onClose: (() -> Void)?
    var query: String { search.currentEditor()?.string ?? search.stringValue }
    var recording: Bool { !recorder.isHidden }
    private(set) var byPrecedence = false
    var composing: Bool { (search.currentEditor() as? NSTextView)?.hasMarkedText() == true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        search.delegate = self
        search.setAccessibilityHelp("검색어를 입력하고 아래 방향키를 눌러 결과로 이동합니다.")
        search.font = .r6Font(ofSize: 13)
        addSubview(search)
        recorder.isHidden = true
        recorder.setAccessibilityElement(true)
        recorder.setAccessibilityRole(.textField)
        recorder.setAccessibilityLabel("검색할 키 기록")
        recorder.onCapture = { [weak self] shortcut in
            guard let self else { return }
            search.stringValue = shortcut.map(ShortcutSearch.exactQuery) ?? ""
            recorder.setAccessibilityValue(search.stringValue)
            changed()
        }
        recorder.onEscape = { [weak self] in self?.focus() }
        recorder.onBlur = { [weak self] in
            guard let self else { return }
            if window?.firstResponder === recorder { focus() }
            else { stopRecording() }
        }
        addSubview(recorder)

        func button(_ button: WorkspaceButton, _ symbol: String, _ name: String, _ action: Selector) {
            button.target = self
            button.action = action
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.symbolConfiguration = .init(pointSize: 14, weight: .regular)
            button.toolTip = name
            button.setAccessibilityLabel(name)
            addSubview(button)
        }
        button(clear, "xmark.circle.fill", "검색 지우기", #selector(clearQuery))
        button(record, "keyboard", "키 기록 (⌥⌘K)", #selector(toggleRecording))
        button(sort, "arrow.up.arrow.down", "적용 우선순위로 정렬 (⌥⌘P)", #selector(toggleSort))
        button(more, "ellipsis", "추가 작업", #selector(showMenu))
        clear.isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let x = bounds.width - 96
        search.frame = NSRect(x: 0, y: 2, width: x - 38, height: 28)
        recorder.frame = search.frame
        clear.frame = NSRect(x: x - 36, y: 3, width: 26, height: 26)
        for (index, button) in [record, sort, more].enumerated() {
            button.frame = NSRect(x: x + CGFloat(index * 32), y: 1, width: 30, height: 30)
        }
    }

    func focus() {
        guard !composing else { return }
        stopRecording()
        window?.makeFirstResponder(search)
        search.currentEditor()?.selectAll(nil)
    }

    func filter(_ text: String) {
        guard !composing else { return }
        stopRecording()
        search.stringValue = text
        if let editor = search.currentEditor() { editor.string = text }
        changed()
        focus()
    }

    private func changed() {
        clear.isHidden = query.isEmpty
        onChange?()
    }

    @objc private func clearQuery() { filter("") }

    func cancelSearch() {
        guard !composing else { return }
        if query.isEmpty { onClose?() } else { clearQuery() }
    }

    @objc func toggleRecording() {
        guard !composing else { return }
        if recording { focus(); return }
        recorder.clear()
        recorder.isHidden = false
        guard window?.makeFirstResponder(recorder) == true else { stopRecording(); return }
        search.placeholderString = "기록할 키를 누르세요. Esc로 종료합니다."
        record.state = .on
        record.contentTintColor = .controlAccentColor
        record.toolTip = "키 기록 종료 (Esc)"
        onRecordingChanged?()
    }

    func stopRecording() {
        guard recording else { return }
        recorder.isHidden = true
        recorder.clear()
        search.placeholderString = "단축키 검색"
        record.state = .off
        record.contentTintColor = .padoSecondary
        record.toolTip = "키 기록 (⌥⌘K)"
        onRecordingChanged?()
    }

    @objc func toggleSort() {
        byPrecedence.toggle()
        sort.state = byPrecedence ? .on : .off
        sort.contentTintColor = byPrecedence ? .controlAccentColor : .padoSecondary
        onChange?()
    }

    @objc private func showMenu() {
        guard !composing else { return }
        let menu = NSMenu.r6Menu()
        for (title, filter) in [("사용자 단축키 보기", "@source:user"), ("기본 단축키 보기", "@source:default"),
                                ("모든 단축키 보기", "")] {
            let item = menu.addItem(withTitle: title, action: #selector(selectFilter(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = filter
            item.state = query == filter ? .on : .off
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -2), in: more)
    }

    @objc private func selectFilter(_ item: NSMenuItem) {
        if let text = item.representedObject as? String { filter(text) }
    }

    func controlTextDidChange(_ notification: Notification) {
        if !composing { changed() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:)):
            onResults?()
        case #selector(NSResponder.cancelOperation(_:)):
            cancelSearch()
        default: return false
        }
        return true
    }
}
