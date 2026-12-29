import AppKit

final class SettingsSidebar: NSView, NSPopoverDelegate {
    weak var panel: NavigationSidebar?
    private let display = ExplorerHeader(title: "화면")
    private let workspace = ExplorerHeader(title: "워크스페이스")
    let night = WorkspaceButton(checkboxWithTitle: "야간 집필 테마", target: nil, action: nil)
    let motion = WorkspaceButton(checkboxWithTitle: "편집기 이동 효과", target: nil, action: nil)
    let systemScrollbars = WorkspaceButton(checkboxWithTitle: "macOS 스크롤 막대", target: nil, action: nil)
    let editorFont = SettingsDetailButton("편집기 폰트", symbol: "textformat")
    let explorer = SettingsDetailButton("사이드바 배치", symbol: "rectangle.split.3x1")
    let sync = SettingsDetailButton("동기화", symbol: "arrow.triangle.2.circlepath")
    private let app = ExplorerHeader(title: "앱")
    let shortcuts = SettingsDetailButton("키보드 단축키", symbol: "keyboard")
    let replacements = SettingsDetailButton("입력 치환", symbol: "character.cursor.ibeam")
    private var replacementDraft: InputReplacementSettings.Draft?
    let release = SettingsDetailButton("업데이트 및 서버", symbol: "arrow.down.circle")
    private var sections: [(ExplorerHeader, [NSButton])] = []
    private weak var anchor: SettingsDetailButton?
    private weak var syncDetails: SyncSettings?
    let popover = NSPopover()

    var hasReplacementDraft: Bool {
        if let body = (popover.contentViewController as? SettingsDetail)?.body as? InputReplacementSettings {
            return body.draft != nil
        }
        return replacementDraft != nil
    }

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        setAccessibilityLabel("설정")
        night.toolTip = "짙은 녹색 배경에서 글을 씁니다. 끄면 이전 화면 모드로 돌아갑니다."
        motion.toolTip = "커서와 행을 부드럽게 이동합니다. macOS의 동작 줄이기가 우선합니다."
        systemScrollbars.setAccessibilityLabel("스크롤 막대에 macOS 설정 사용")
        systemScrollbars.toolTip = "켜면 앱 전체에서 macOS 설정을 따릅니다. 끄면 스크롤을 멈춘 뒤 막대가 사라집니다."
        night.action = #selector(changeCheckbox(_:))
        motion.action = #selector(changeCheckbox(_:))
        systemScrollbars.action = #selector(changeCheckbox(_:))
        editorFont.action = #selector(showEditorFont)
        explorer.action = #selector(showExplorer)
        sync.action = #selector(showSync)
        shortcuts.action = #selector(showShortcuts)
        replacements.action = #selector(showReplacements)
        release.action = #selector(showRelease)
        sections = [(display, [night, motion, systemScrollbars, editorFont]),
                    (workspace, [explorer, sync]), (app, [shortcuts, replacements, release])]
        for (header, buttons) in sections {
            header.onToggle = { [weak self, weak header] in
                guard let self, let header else { return }
                dismissPopover()
                if header.expanded, let focus = window?.firstResponder as? NSButton, buttons.contains(focus) {
                    window?.makeFirstResponder(header)
                }
                header.expanded.toggle()
                refresh()
            }
            addSubview(header)
            for button in buttons {
                button.target = self
                button.font = .r6Font(ofSize: 13)
                addSubview(button)
            }
        }
        popover.delegate = self
        popover.behavior = .transient
        popover.animates = false
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: AppSettings.changed, object: nil)
        updateShortcut()
        NotificationCenter.default.addObserver(self, selector: #selector(updateShortcut),
                                               name: DesktopCommandCenter.didChange, object: DesktopCommandCenter.shared)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func updateShortcut() {
        shortcuts.toolTip = DesktopCommand.keyboardShortcuts.current.toolTip
    }

    @objc func refresh() {
        night.state = AppSettings.nightTheme ? .on : .off
        motion.state = AppSettings.editorMotion ? .on : .off
        systemScrollbars.state = AppSettings.useSystemScrollbars ? .on : .off
        for (header, buttons) in sections {
            for button in buttons { button.isHidden = !header.expanded }
        }
        refreshSync()
        if anchor?.isHidden == true { dismissPopover() }
        needsLayout = true
    }

    func refreshSync() {
        guard panel?.controller?.isPanelVisible(.settings) == true else { return }
        let hidden = !workspace.expanded || panel?.controller?.syncUI.binding == nil
        if sync.isHidden != hidden {
            sync.isHidden = hidden
            needsLayout = true
        }
        if hidden && anchor === sync { dismissPopover() }
        syncDetails?.refresh()
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        // Allow all nine controls and three headers in the shortest split panel (246 pt).
        let compact = bounds.height < 331
        let sectionGap: CGFloat = compact ? 1 : 7
        var y: CGFloat = compact ? 3 : 5
        let rows = sections.lazy.flatMap { $0.1 }.filter { !$0.isHidden }
        let available = bounds.height - y - 2 * sectionGap - CGFloat(sections.count) * (SidebarLayout.rowHeight + 1)
        let rowHeight = min(27, max(19, floor(available / max(1, CGFloat(rows.count)))))
        for (header, buttons) in sections {
            header.frame = NSRect(x: 0, y: y, width: width, height: SidebarLayout.rowHeight)
            y = header.frame.maxY + 1
            for button in buttons where !button.isHidden {
                let leading = button is SettingsDetailButton ? 0 : SidebarLayout.leading - 2
                button.frame = NSRect(x: leading, y: y, width: max(0, width - leading), height: rowHeight)
                y = button.frame.maxY
            }
            y += sectionGap
        }
    }

    private var items: [NSView] {
        sections.flatMap { header, buttons in
            [header as NSView] + buttons.filter { !$0.isHidden && $0.isEnabled }
        }
    }

    func focusFirstItem() {
        window?.makeFirstResponder(display.expanded ? night : display)
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.option, .control, .shift, .command]).isEmpty,
              let focus = window?.firstResponder as? NSView else { super.keyDown(with: event); return }
        let entries = items
        guard let index = entries.firstIndex(of: focus) else { super.keyDown(with: event); return }
        switch event.keyCode {
        case 125, 126:
            let next = event.keyCode == 125 ? index + 1 : index - 1
            if entries.indices.contains(next) { window?.makeFirstResponder(entries[next]) }
        case 36, 76: (focus as? NSButton)?.performClick(nil)
        case 53: cancelOperation(nil)
        default: super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if popover.isShown { dismissPopover() }
        else { panel?.controller?.hidePanel(.settings) }
    }

    @objc private func changeCheckbox(_ button: NSButton) {
        dismissPopover()
        let enabled = button.state == .on
        if button === night { AppSettings.nightTheme = enabled }
        if button === motion { AppSettings.editorMotion = enabled }
        if button === systemScrollbars { AppSettings.useSystemScrollbars = enabled }
    }

    @objc private func showEditorFont() {
        let body = EditorFontSettings()
        show(body, for: editorFont, focus: body.family)
    }

    @objc private func showReplacements() {
        let body = InputReplacementSettings(draft: replacementDraft)
        body.onClose = { [weak self] in self?.dismissPopover() }
        show(body, for: replacements, focus: body.toggle)
    }

    @objc private func showShortcuts() {
        guard let owner = panel?.controller, owner.isPanelVisible(.settings) else { return }
        dismissPopover()
        window?.makeFirstResponder(shortcuts)
        owner.showKeyboardShortcuts(shortcuts)
    }

    @objc private func showRelease() {
        let body = ReleaseSettings()
        body.onChangeServer = { [weak self] target in
            self?.dismissPopover()
            (NSApp.delegate as? WorkspaceApplication)?.switchServer(to: target)
        }
        body.onCheck = { [weak self] in
            self?.dismissPopover()
            AppUpdates.shared.checkForUpdates()
        }
        show(body, for: release, focus: body.subscription)
    }

    @objc private func showExplorer() {
        guard let owner = panel?.controller else { return }
        let body = ExplorerSettings(owner: owner)
        show(body, for: explorer, focus: body.explorer)
    }

    @objc func showSync() {
        guard let owner = panel?.controller, owner.syncUI.binding != nil else { return }
        if !workspace.expanded {
            workspace.expanded = true
            refresh()
        }
        let body = SyncSettings(owner: owner)
        syncDetails = body
        show(body, for: sync, focus: body.toggle)
    }

    private func show(_ body: NSView, for button: SettingsDetailButton, focus: NSControl) {
        guard panel?.controller?.isPanelVisible(.settings) == true, !button.isHidden, window?.isVisible == true else { return }
        let same = anchor === button
        dismissPopover()
        guard !same else { return }
        layoutSubtreeIfNeeded()
        let detail = SettingsDetail(button.title, body: body, popover: popover)
        popover.contentViewController = detail
        anchor = button
        button.expanded = true
        window?.makeFirstResponder(button)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: SidebarLayout.popoverEdge(for: button))
        detail.view.window?.makeFirstResponder(focus)
    }

    func dismissPopover() {
        if popover.isShown { popover.close() }
    }

    func popoverDidClose(_ notification: Notification) {
        if let body = (popover.contentViewController as? SettingsDetail)?.body as? InputReplacementSettings {
            replacementDraft = body.draft
        }
        anchor?.expanded = false
        anchor = nil
        popover.contentViewController = nil
    }
}
