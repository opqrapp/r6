import AppKit

final class ShortcutSettings: NSView {
    let toolbar = ShortcutToolbar(frame: .zero)
    let table: ShortcutTable
    let center: DesktopCommandCenter
    private let title = NSTextField.r6Label("키보드 단축키")
    let jsonButton = WorkspaceButton("JSON")
    private(set) var jsonEditor: ShortcutJSONEditor?
    private let close = WorkspaceButton("닫기")
    private let status = NSTextField.r6Label("")
    private let scope = NSTextField.r6Label("변경한 단축키는 이 Mac의 모든 \(AppChannel.productName) 창에 적용됩니다.")
    private(set) var bindingEditor: ShortcutBindingEditor?
    private var listViews: [NSView] { [title, jsonButton, close, toolbar, table, status, scope] }
    var onClose: (() -> Void)?
    override var isFlipped: Bool { true }

    init(center: DesktopCommandCenter) {
        self.center = center
        table = ShortcutTable(center: center)
        super.init(frame: .zero)
        setAccessibilityRole(.group)
        setAccessibilityLabel(title.stringValue)
        title.font = .r6Font(ofSize: 17, weight: .semibold)
        jsonButton.target = self
        jsonButton.action = #selector(openJSON)
        jsonButton.toolTip = "키보드 단축키 열기 (JSON)"
        jsonButton.setAccessibilityLabel("단축키 JSON 직접 편집")
        jsonButton.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        jsonButton.refusesFirstResponder = true
        close.target = self
        close.action = #selector(done)
        close.bezelStyle = .rounded
        close.refusesFirstResponder = true
        close.toolTip = "닫기 (Esc)"
        close.setAccessibilityLabel("키보드 단축키 닫기")
        status.font = .r6Font(ofSize: 12)
        status.lineBreakMode = .byTruncatingTail
        scope.font = .r6Font(ofSize: 12)
        scope.textColor = .secondaryLabelColor
        for view in listViews { addSubview(view) }

        toolbar.onChange = { [weak self] in self?.reload() }
        toolbar.onRecordingChanged = { [weak self] in self?.updateStatus() }
        toolbar.onResults = { [weak self] in self?.table.focusSelection() }
        toolbar.onClose = { [weak self] in self?.done() }
        table.onClose = { [weak self] in self?.done() }
        table.onSearch = { [weak self] in self?.toolbar.focus() }
        table.onAdd = { [weak self] in self?.edit($0, adding: true) }
        table.onEndWhen = { [weak self] in self?.reload() }
        table.onEdit = { [weak self] in self?.edit($0) }
        table.onRemove = { [weak self] in self?.change($0, reset: false) }
        table.onReset = { [weak self] in self?.change($0, reset: true) }
        table.onShowSame = { [weak self] command in
            if let shortcut = command.shortcut { self?.showSame(shortcut) }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(bindingsChanged),
                                               name: DesktopCommandCenter.didChange, object: center)
        reload()
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let width = bounds.width
        let footer = bounds.height - 62
        title.frame = NSRect(x: 20, y: 17, width: width - 128, height: 24)
        jsonButton.frame = NSRect(x: width - 88, y: 13, width: 68, height: 30)
        toolbar.frame = NSRect(x: 20, y: 52, width: width - 40, height: 32)
        table.frame = NSRect(x: 20, y: 96, width: width - 40, height: max(0, footer - 96))
        status.frame = NSRect(x: 20, y: footer + 11, width: width - 144, height: 18)
        scope.frame = NSRect(x: 20, y: footer + 32, width: width - 144, height: 18)
        close.frame = NSRect(x: width - 108, y: footer + 16, width: 88, height: 30)
    }

    private func showEditor(_ editor: NSView) {
        assert((bindingEditor == nil) != (jsonEditor == nil))
        for view in listViews { view.isHidden = true }
        editor.frame = bounds
        editor.autoresizingMask = [.width, .height]
        addSubview(editor)
    }

    private func showList(restoring rule: DesktopCommand? = nil, matching shortcut: CommandShortcut? = nil) {
        bindingEditor?.removeFromSuperview()
        bindingEditor = nil
        jsonEditor?.removeFromSuperview()
        jsonEditor = nil
        for view in listViews { view.isHidden = false }
        if let shortcut { showSame(shortcut); return }
        reload(restoring: rule)
        if let rule, table.selected == rule { table.focusSelection() }
        else { toolbar.focus() }
    }

    @objc func openJSON() {
        guard bindingEditor == nil, jsonEditor == nil, !toolbar.composing, table.whenCell?.composing != true else { return }
        toolbar.stopRecording()
        if let cell = table.whenCell { table.pauseWhen(cell) }
        let rule = window?.firstResponder === table.list ? table.selected : nil
        let editor = ShortcutJSONEditor(center: center)
        editor.onClose = { [weak self] in self?.showList(restoring: rule) }
        jsonEditor = editor
        showEditor(editor)
        editor.focus()
    }

    @objc private func done() {
        guard bindingEditor == nil, jsonEditor == nil, !toolbar.composing, table.whenCell?.composing != true else { return }
        onClose?()
    }

    @objc private func bindingsChanged() {
        guard bindingEditor == nil, jsonEditor == nil, !table.editingWhen else { return }
        let restore = window?.firstResponder === table.list
        reload()
        if restore && table.selectedID == nil { toolbar.focus() }
    }

    private func reload(restoring rule: DesktopCommand? = nil) {
        let query = toolbar.query
        let filter = ShortcutSearch(query)
        var matches = center.editorCommands.filter { filter.matches($0, customized: $0.isUserBinding) }
        if toolbar.byPrecedence { matches.reverse() }
        else { matches.sort(by: ShortcutSearch.comesBefore) }
        table.show(matches, query: query, restoring: rule)
        updateStatus()
    }

    private func updateStatus() {
        if center.needsRepair {
            status.textColor = .systemRed
            status.stringValue = "일부 규칙을 적용하지 못했습니다. JSON을 열어 수정하세요."
            return
        }
        status.textColor = .padoSecondary
        let hint = toolbar.recording ? "키 기록 중 · Esc로 종료" : "더블클릭 또는 Return으로 변경 · ⇧Return으로 추가"
        status.stringValue = "\(table.items.count)개 항목   ·   \(hint)"
        status.toolTip = nil
    }

    private func showSame(_ shortcut: CommandShortcut) {
        toolbar.filter(ShortcutSearch.exactQuery(for: shortcut))
        table.focusSelection()
    }

    private func change(_ command: DesktopCommand, reset: Bool) {
        guard bindingEditor == nil, jsonEditor == nil, center.editorCommands.contains(command) else { return }
        let error = reset ? center.resetShortcut(for: command.id) : center.change(command, shortcut: nil, when: "")
        if let error {
            status.textColor = .systemRed
            status.stringValue = error
            status.toolTip = error
            NSAccessibility.post(element: self, notification: .announcementRequested,
                                 userInfo: [.announcement: error, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    func edit(_ command: DesktopCommand, adding: Bool = false) {
        guard let window, bindingEditor == nil, jsonEditor == nil, !toolbar.composing,
              table.whenCell?.composing != true,
              center.isConfigurable(command.id), center.editorCommands.contains(command) else { return }
        toolbar.stopRecording()
        let capture = ShortcutBindingEditor(command: command, center: center, adding: adding)
        capture.onClose = { [weak self] in
            guard let self else { return }
            showList(restoring: bindingEditor?.saved ?? command)
        }
        capture.onShowMatches = { [weak self] shortcut in self?.showList(matching: shortcut) }
        bindingEditor = capture
        showEditor(capture)
        if !window.makeFirstResponder(capture.recorder) { showList(restoring: command) }
    }
}
