import AppKit

/// Stays below the account button even when the split view is resized or collapsed.
final class AccountMenu: NSView {
    private unowned let button: WorkspaceAccountButton
    private unowned let owner: WorkspaceWindow
    private weak var library: WorkspaceLibrary?
    private var badge: AccountBadge?
    private var rows: [AccountMenuRow] = []
    private var bottom: CGFloat = 0
    private var atHome = true
    private var pending: String?
    private var edit: InlineNameEditor?
    var isEditing: Bool { edit != nil }
    var draft: String? {
        guard let edit, let badge else { return pending }
        let name = edit.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == badge.name ? nil : name
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(button: WorkspaceAccountButton, owner: WorkspaceWindow) {
        self.button = button
        self.owner = owner
        library = owner.panel.explorerLibrary
        super.init(frame: NSRect(x: 0, y: 0, width: 248, height: 214))
        setAccessibilityLabel("사용자 메뉴")
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowOpacity = 0.23
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -4)
        autoresizingMask = [.minXMargin, .minYMargin]
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 13, yRadius: 13)
        NSColor.padoPopover.setFill()
        shape.fill()
        NSColor.padoTabOutline.setStroke()
        shape.stroke()
    }

    func present(draft: String?) {
        badge = button.badge
        pending = draft
        home()
    }

    func updatePhoto() {
        if atHome, badge != nil { rows.first?.photo = button.photo }
    }

    private func begin(_ title: String? = nil) {
        edit?.suppressBlur = true
        window?.makeFirstResponder(self)
        edit = nil
        subviews.forEach { $0.removeFromSuperview() }
        rows.removeAll()
        bottom = 6
        atHome = title == nil
        if let title {
            row(title, "chevron.left") { [weak self] in self?.home() }
            divider()
        }
    }

    private func finish() {
        guard let root = superview else { return }
        let height = bottom + 6
        frame = NSRect(x: root.bounds.maxX - bounds.width - 10,
                       y: root.bounds.maxY - WorkspaceTitlebar.height - height, width: bounds.width, height: height)
        needsDisplay = true
    }

    private func add(_ view: NSView, height: CGFloat, inset: CGFloat = 6) {
        view.frame = NSRect(x: inset, y: bottom, width: bounds.width - 2 * inset, height: height)
        addSubview(view)
        bottom += height
    }

    private func row(_ title: String, _ symbol: String, hint: String = "", badge: AccountBadge? = nil,
                     action: @escaping () -> Void) {
        let item = AccountMenuRow(title, symbol: symbol, hint: hint, badge: badge, action: action)
        rows.append(item)
        add(item, height: badge == nil ? 32 : 58)
    }

    private func divider() {
        bottom += 4
        let line = NSBox()
        line.boxType = .separator
        add(line, height: 1, inset: 14)
        bottom += 4
    }

    private func label(_ title: String) {
        let text = NSTextField.r6Label(title)
        text.font = .r6Font(ofSize: 12)
        text.textColor = .padoSecondary
        text.lineBreakMode = .byTruncatingMiddle
        text.toolTip = title
        add(text, height: 20, inset: 16)
    }

    private func home() {
        begin()
        if let badge {
            row(badge.name, "pencil", badge: badge) { [weak self] in self?.profile() }
            updatePhoto()
        } else {
            label("이 Mac에서 사용 중")
        }
        divider()
        row(DesktopCommand.settings.title, "gearshape", hint: DesktopCommand.settings.current.shortcut?.label ?? "") { [weak self] in
            guard let self else { return }
            button.dismiss()
            owner.showSettings(nil)
        }
        let mode = AppSettings.nightTheme ? "야간 집필" : AppSettings.appearanceMode.title
        row("화면 모드", "circle.lefthalf.filled", hint: mode + "  ›") { [weak self] in self?.appearanceOptions() }
        if badge != nil {
            row("조직 관리", "building.2") { [weak self] in
                guard let self, isCurrent else { return }
                button.dismiss()
                if !owner.isPanelVisible(.organizations) { owner.selectPanel(.organizations) }
                owner.window?.makeFirstResponder(owner.panel.organizations.tree)
            }
            divider()
            row("로그아웃…", "rectangle.portrait.and.arrow.right") { [weak self] in self?.confirmLogout() }
        }
        finish()
    }

    private var isCurrent: Bool {
        guard let library, owner.panel.explorerLibrary === library, button.badge == badge,
              button.popup === self else { return false }
        guard let app = NSApp.delegate as? WorkspaceApplication else { return true }
        return app.current === library
    }

    private func appearanceOptions() {
        begin("화면 모드")
        for mode in AppSettings.AppearanceMode.allCases {
            let symbol = switch mode {
            case .system: "desktopcomputer"
            case .light: "sun.max"
            case .dark: "moon"
            }
            let selected = !AppSettings.nightTheme && AppSettings.appearanceMode == mode
            row(mode == .system ? "시스템 설정 따르기" : mode.title, symbol, hint: selected ? "✓" : "") {
                [weak self] in
                AppSettings.appearanceMode = mode
                self?.appearanceOptions()
            }
        }
        finish()
    }

    private func profile() {
        guard let badge, isCurrent else { return }
        begin("내 프로필")
        label(badge.person.email)
        label("표시 이름")
        let editor = InlineNameEditor(placeholder: "표시 이름", value: pending ?? badge.name)
        edit = editor
        editor.onSubmit = { [weak self] name in
            guard let self, isCurrent else { return }
            if name == badge.name { home(); return }
            badge.save(name: name)
        }
        editor.onCancel = { [weak self] in self?.home() }
        add(editor, height: 28, inset: 13)
        pending = nil
        label("이 Mac에서만 표시됩니다.")
        bottom += 4
        finish()
        editor.focus()
    }

    private func confirmLogout() {
        guard let badge, isCurrent else { return }
        begin("로그아웃")
        label(badge.person.email)
        label("열린 문서를 저장하고 창을 모두 닫습니다.")
        label("미전송 변경은 이 Mac에 남습니다.")
        divider()
        row("취소", "xmark") { [weak self] in self?.home() }
        row("이 Mac에서 로그아웃", "rectangle.portrait.and.arrow.right") { [weak self] in
            guard let self, isCurrent, let app = NSApp.delegate as? WorkspaceApplication else { return }
            button.dismiss()
            app.logout(nil)
        }
        finish()
    }

    override func cancelOperation(_ sender: Any?) {
        if atHome { button.dismiss() }
        else { home() }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: cancelOperation(nil)
        case 125, 126:
            guard !rows.isEmpty else { return }
            let down = event.keyCode == 125
            let index = rows.firstIndex { $0 === window?.firstResponder } ?? (down ? -1 : 0)
            window?.makeFirstResponder(rows[(index + (down ? 1 : -1) + rows.count) % rows.count])
        default: super.keyDown(with: event)
        }
    }
}
