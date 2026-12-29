import AppKit

final class ShortcutSettings: NSView {
    let toolbar = ShortcutToolbar(frame: .zero)
    let table: ShortcutTable
    let center: DesktopCommandCenter
    private let title = NSTextField.r6Label("키보드 단축키")
    let jsonButton = WorkspaceButton("JSON")
    private(set) var jsonEditor: ShortcutJSONEditor?
    private let close = ExplorerHeader.makeButton()
    private let status = NSTextField.r6Label("")
    private(set) var overlay: ShortcutOverlay?
    var onClose: (() -> Void)?
    override var isFlipped: Bool { true }

    init(center: DesktopCommandCenter) {
        self.center = center
        table = ShortcutTable(center: center)
        super.init(frame: .zero)
        setAccessibilityRole(.group)
        setAccessibilityLabel(title.stringValue)
        title.font = .r6Font(ofSize: 14, weight: .semibold)
        jsonButton.target = self
        jsonButton.action = #selector(openJSON)
        jsonButton.toolTip = "키보드 단축키 열기 (JSON)"
        jsonButton.setAccessibilityLabel("단축키 JSON 직접 편집")
        jsonButton.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        jsonButton.refusesFirstResponder = true
        close.target = self
        close.action = #selector(done)
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        close.toolTip = "닫기 (Esc)"
        close.setAccessibilityLabel("키보드 단축키 닫기")
        status.font = .r6Font(ofSize: 12)
        status.lineBreakMode = .byTruncatingTail
        for view in [title, jsonButton, close, toolbar, table, status] { addSubview(view) }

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
        title.frame = NSRect(x: 19, y: 14, width: bounds.width - 145, height: 21)
        jsonButton.frame = NSRect(x: bounds.maxX - 111, y: 9, width: 66, height: 28)
        jsonEditor?.frame = bounds
        close.frame = NSRect(x: bounds.maxX - 42, y: 8, width: 32, height: 30)
        toolbar.frame = NSRect(x: 18, y: 44, width: bounds.width - 36, height: 32)
        table.frame = NSRect(x: 12, y: 88, width: bounds.width - 24, height: max(0, bounds.height - 122))
        status.frame = NSRect(x: 19, y: bounds.height - 26, width: bounds.width - 38, height: 18)
        overlay?.frame = bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.padoPaper.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
    }

    @objc func openJSON() {
        guard overlay == nil, jsonEditor == nil, !toolbar.composing, table.whenCell?.composing != true else { return }
        toolbar.stopRecording()
        if let cell = table.whenCell { table.pauseWhen(cell) }
        let restoreList = window?.firstResponder === table.list
        let editor = ShortcutJSONEditor(center: center)
        editor.onClose = { [weak self] in
            guard let self else { return }
            jsonEditor?.removeFromSuperview()
            jsonEditor = nil
            reload()
            if restoreList { table.focusSelection() } else { toolbar.focus() }
        }
        editor.frame = bounds
        jsonEditor = editor
        addSubview(editor)
        editor.focus()
    }

    @objc private func done() {
        guard overlay == nil, jsonEditor == nil, !toolbar.composing, table.whenCell?.composing != true else { return }
        onClose?()
    }

    @objc private func bindingsChanged() {
        guard overlay == nil, jsonEditor == nil, !table.editingWhen else { return }
        let restore = window?.firstResponder === table.list
        reload()
        if restore && table.selectedID == nil { toolbar.focus() }
    }

    private func reload(selecting id: String? = nil, preferred: DesktopCommand? = nil) {
        let query = toolbar.query
        let filter = ShortcutSearch(query)
        var matches = center.editorCommands.filter { filter.matches($0, customized: $0.isUserBinding) }
        if toolbar.byPrecedence { matches.reverse() }
        else { matches.sort(by: ShortcutSearch.comesBefore) }
        table.show(matches, selecting: id ?? table.selectedID, query: query, preferred: preferred)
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
        guard overlay == nil, jsonEditor == nil, center.editorCommands.contains(command) else { return }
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
        guard let window, overlay == nil, jsonEditor == nil, !toolbar.composing,
              center.isConfigurable(command.id), center.editorCommands.contains(command) else { return }
        toolbar.stopRecording()
        let capture = ShortcutOverlay(command: command, center: center, adding: adding)
        capture.frame = bounds
        capture.onClose = { [weak self] in self?.endEditing(command.id) }
        capture.onShowMatches = { [weak self] shortcut in self?.endEditing(command.id, showing: shortcut) }
        overlay = capture
        addSubview(capture)
        if !window.makeFirstResponder(capture.recorder) { endEditing(command.id) }
    }

    private func endEditing(_ id: String, showing shortcut: CommandShortcut? = nil) {
        let saved = overlay?.saved
        overlay?.removeFromSuperview()
        overlay = nil
        if let shortcut { showSame(shortcut); return }
        reload(selecting: id, preferred: saved)
        if table.selectedID == id { table.focusSelection() }
        else { toolbar.focus() }
    }
}
