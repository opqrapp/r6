import AppKit

/// The bar owns only transient controls. The editor validates and applies each command.
final class SelectionFormatBar: NSView, NSPopoverDelegate {
    enum Action: Hashable {
        case row(RowStyle), bold, italic, strike, code, link, comment
    }

    var onAction: ((Action) -> Bool)?
    var detectLink: (() -> String?)?
    var onLink: ((String?) -> String?)?
    var onRowsChange: ((Bool) -> Void)?
    var onReturnFocus: (() -> Void)?

    private let main = SelectionFormatPopoverSurface()
    private let rows = SelectionFormatRowMenu()
    let rowPopover = NSPopover()
    private let linkEditor = SelectionFormatLink()
    private let errorLabel = NSTextField.r6Label("")
    private let toggle = SelectionFormatButton("rows", "행 서식")
    private let comment = SelectionFormatButton("comment", CommentCommands.add.current.toolTip, "bubble.left")
    private var recent = RecentRowStyles()
    private var appliedRow = false
    private let shortcuts = SelectionFormatRecents()
    private var motionEnabled = false
    private let tools: [(Action, SelectionFormatButton)] = [
        (.bold, SelectionFormatButton("bold", "굵게", "bold")),
        (.italic, SelectionFormatButton("italic", "기울임", "italic")),
        (.strike, SelectionFormatButton("strike", "취소선", "strikethrough")),
        (.code, SelectionFormatButton("code", "인라인 코드", "chevron.left.forwardslash.chevron.right")),
        (.link, SelectionFormatButton("link", "링크", "link"))
    ]
    private let dividers = [NSBox(), NSBox()]
    private var placement: SelectionFormatPlacement?
    private var reopenRowsAfterLink = false
    private var href: String?
    private var canUnlink = false
    private var offersLinkChoices = false
    private var linkDraft: String?
    private(set) var editingLink = false
    var rowsOpen: Bool { rowPopover.isShown }
    var pinsPosition: Bool { rowsOpen || editingLink || appliedRow }
    var hasLinkDraft: Bool { linkDraft != nil }
    var linkField: NSTextField { linkEditor.field }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        setAccessibilityLabel("텍스트 서식")
        addSubview(main)
        rowPopover.delegate = self
        rowPopover.behavior = .transient
        rowPopover.animates = false
        rowPopover.contentViewController = SettingsDetail("행 서식", body: rows, popover: rowPopover)
        addSubview(linkEditor)
        errorLabel.font = .r6Font(ofSize: 12)
        errorLabel.textColor = .systemRed
        errorLabel.backgroundColor = .windowBackgroundColor
        errorLabel.drawsBackground = true
        errorLabel.alignment = .center
        errorLabel.lineBreakMode = .byTruncatingTail
        addSubview(errorLabel)
        for (action, button) in tools {
            button.invoke = { [weak self, weak button] in
                if action == .link, let button, self?.offersLinkChoices == true {
                    self?.linkScopeMenu().popUp(positioning: nil, at: .zero, in: button)
                } else if action == .link { self?.beginLink() }
                else { _ = self?.onAction?(action) }
            }
            main.addSubview(button)
        }
        comment.invoke = { [weak self] in _ = self?.onAction?(.comment) }
        main.addSubview(comment)
        NotificationCenter.default.addObserver(self, selector: #selector(updateCommentShortcut),
                                               name: DesktopCommandCenter.didChange, object: DesktopCommandCenter.shared)
        shortcuts.onSelect = { [weak self] in self?.select($0, fromMenu: false) }
        main.addSubview(shortcuts)
        toggle.imagePosition = .imageOnly
        toggle.invoke = { [weak self] in
            guard let self, !closeRows() else { return }
            showRows()
        }
        main.addSubview(toggle)
        for divider in dividers {
            divider.boxType = .separator
            main.addSubview(divider)
        }
        rows.onSelect = { [weak self] in self?.select($0, fromMenu: true) }
        linkEditor.onSubmit = { [weak self] in self?.submit($0) }
        linkEditor.onCancel = { [weak self] in self?.finishLink() }
        linkEditor.onChange = { [weak self] in self?.setLinkError(nil) }
    }

    required init?(coder: NSCoder) { nil }

    private func select(_ style: RowStyle, fromMenu: Bool) {
        guard onAction?(.row(style)) == true else { return }
        appliedRow = true
        guard recent.record(style, fromMenu: fromMenu) else { return }
        placement = placement?.replacingRecents(count: recent.displayed.count)
        arrange(slideRecents: motionEnabled)
    }

    func update(row: RowStyle?, states: [Action: NSControl.StateValue], disabled: [Action: String],
                link: String?, canComment: Bool, motionEnabled: Bool, linkChoices: Bool) {
        self.motionEnabled = motionEnabled
        if !motionEnabled { shortcuts.stopSliding() }
        href = link
        offersLinkChoices = linkChoices
        // AppKit can cycle the button's mixed state before dispatching its action.
        canUnlink = link != nil || states[.link] == .mixed
        rows.update(row: row, disabled: disabled)
        for (action, button) in tools {
            button.isEnabled = disabled[action] == nil
            button.state = states[action] ?? .off
            var help = disabled[action]
            if help == nil {
                switch action {
                case .bold where row.map({ (1...6).contains($0.rawValue) }) == true:
                    help = "굵게 · 제목 굵기 유지"
                case .strike where row == .checked: help = "취소선 · 완료 표시 유지"
                case .link where linkChoices: help = "링크 주소 편집 또는 선택한 글자에 링크 적용"
                case .link where link != nil: help = "링크 편집"
                default: break
                }
            }
            if action == .link {
                button.title = linkChoices ? "▾" : ""
                button.imagePosition = linkChoices ? .imageLeading : .imageOnly
            }
            button.toolTip = help ?? button.accessibilityLabel()
            button.setAccessibilityHelp(help)
        }
        comment.isHidden = !canComment
        dividers[0].isHidden = !canComment
        layoutButtons()
    }

    @objc private func updateCommentShortcut() {
        comment.toolTip = CommentCommands.add.current.toolTip
        comment.setAccessibilityLabel(comment.toolTip)
    }

    func place(in area: NSRect, target: NSRect, selection: NSRect, pinned: Bool) {
        placement = SelectionFormatPlacement(area: area, target: target, selection: selection,
                                            canComment: !comment.isHidden, recentCount: recent.displayed.count,
                                            pinned: pinned ? placement : nil)
        isHidden = placement == nil
        if isHidden { closeRows() }
        arrange()
    }

    func reset() {
        shortcuts.stopSliding()
        closeRows()
        placement = nil
        appliedRow = false
        recent.refresh()
        reopenRowsAfterLink = false
        editingLink = false
        linkDraft = nil
        isHidden = true
        linkField.abortEditing()
        linkField.stringValue = ""
    }

    private func showRows() {
        guard let placement, !editingLink, !isHidden, let window, window.isVisible else { return }
        let edge: NSRectEdge = placement.above != toggle.isFlipped ? .maxY : .minY
        rowPopover.appearance = window.effectiveAppearance
        rowPopover.show(relativeTo: toggle.bounds, of: toggle, preferredEdge: edge)
        layoutButtons()
        onRowsChange?(rowsOpen)
    }

    // The toolbar and its popover are a single interaction, including the link editor.
    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        guard let event = NSApp.currentEvent, event.window === window,
              event.type == .leftMouseDown || event.type == .leftMouseUp else { return true }
        return !bounds.contains(convert(event.locationInWindow, from: nil))
    }

    func popoverDidClose(_ notification: Notification) {
        rows.clearCursor()
        layoutButtons()
        onRowsChange?(false)
    }

    @discardableResult
    func closeRows() -> Bool {
        guard rowsOpen else { return false }
        rowPopover.close()
        return true
    }

    func handle(_ event: NSEvent) -> Bool {
        guard rowsOpen, !isHidden,
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        if event.keyCode == 53 { return closeRows() }
        return rows.handle(event.keyCode)
    }

    func beginLink(value: String? = nil, automatic: Bool = false) {
        guard !isHidden, !editingLink, let button = tools.first(where: { $0.0 == .link })?.1,
              button.isEnabled else { return }
        shortcuts.stopSliding()
        reopenRowsAfterLink = closeRows()
        editingLink = true
        let address = value ?? linkDraft ?? href ?? (canUnlink ? nil : detectLink?())
        linkEditor.prepare(address, canUnlink: canUnlink || automatic)
        setLinkError(nil)
        linkEditor.focus()
    }

    private func setLinkError(_ error: String?) {
        errorLabel.stringValue = error ?? ""
        errorLabel.toolTip = error
        linkField.setAccessibilityHelp(error)
        arrange()
    }

    // The owner calls reset() when the selection changes, including a pane switch.
    func suspendLink() {
        guard editingLink else { return }
        linkDraft = linkField.currentEditor()?.string ?? linkField.stringValue
        editingLink = false
        reopenRowsAfterLink = false
        arrange()
    }

    private func submit(_ value: String?) {
        guard editingLink, let onLink else { return }
        if let error = onLink(value) {
            setLinkError(error)
            window?.makeFirstResponder(linkField)
            return
        }
        finishLink()
    }

    private func finishLink() {
        guard editingLink else { return }
        editingLink = false
        linkDraft = nil
        onReturnFocus?()
        arrange()
        if reopenRowsAfterLink { showRows() }
        reopenRowsAfterLink = false
    }

    private func arrange(slideRecents: Bool = false) {
        guard let placement else { return }
        main.isHidden = editingLink
        linkEditor.isHidden = !editingLink
        errorLabel.isHidden = !editingLink || errorLabel.stringValue.isEmpty
        let (base, error) = placement.frames(showLinkError: !errorLabel.isHidden,
                                             linkWidth: editingLink ? linkEditor.preferredWidth : nil)
        frame = errorLabel.isHidden ? base : base.union(error)
        main.frame = base.offsetBy(dx: -frame.minX, dy: -frame.minY)
        linkEditor.frame = main.frame
        if !errorLabel.isHidden { errorLabel.frame = error.offsetBy(dx: -frame.minX, dy: -frame.minY) }
        layoutButtons(slideRecents: slideRecents)
        needsDisplay = true
    }

    private func layoutButtons(slideRecents: Bool = false) {
        guard let layout = placement?.controls else { return }
        assert(tools.count == SelectionFormatLayout.toolCount)
        toggle.state = rowsOpen ? .on : .off
        toggle.setAccessibilityExpanded(rowsOpen)
        toggle.image = rowsOpen ? SelectionFormatButton.rowsExpanded : SelectionFormatButton.rowsCollapsed
        toggle.frame = layout.toggle
        comment.frame = layout.comment
        shortcuts.update(frames: layout.recents, styles: recent.displayed, menu: rows, animate: slideRecents)
        dividers[0].frame = layout.leadingDivider
        dividers[1].frame = layout.trailingDivider
        for (index, entry) in tools.enumerated() {
            entry.1.frame = layout.tool(at: index)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}
