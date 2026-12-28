import AppKit

/// The bar owns only transient controls. The editor validates and applies each command.
final class SelectionFormatBar: NSView {
    enum Action: Hashable {
        case row(RowStyle), bold, italic, strike, code, link, comment
    }

    var onAction: ((Action) -> Void)?
    var detectLink: (() -> String?)?
    var onLink: ((String?) -> String?)?
    var onRowsChange: ((Bool) -> Void)?
    var onReturnFocus: (() -> Void)?

    private let main = SelectionFormatSurface()
    private let rows = SelectionFormatRowMenu()
    private let linkEditor = SelectionFormatLink()
    private let errorLabel = NSTextField.r6Label("")
    private let toggle = SelectionFormatButton("rows", "행 서식", "chevron.down", title: "행 서식")
    private let comment = SelectionFormatButton("comment", "댓글 추가 (⇧⌘M)", "bubble.left", title: "댓글")
    private let tools: [(Action, SelectionFormatButton)] = [
        (.bold, SelectionFormatButton("bold", "굵게", "bold")),
        (.italic, SelectionFormatButton("italic", "기울임", "italic")),
        (.strike, SelectionFormatButton("strike", "취소선", "strikethrough")),
        (.code, SelectionFormatButton("code", "인라인 코드", "chevron.left.forwardslash.chevron.right")),
        (.link, SelectionFormatButton("link", "링크", "link"))
    ]
    private let dividers = [NSView(), NSView()]
    private var placement: SelectionFormatPlacement?
    private var expanded = false
    private var href: String?
    private var canUnlink = false
    private var linkDraft: String?
    private(set) var editingLink = false
    var rowsOpen: Bool { expanded && !editingLink }
    var hasLinkDraft: Bool { linkDraft != nil }
    var linkField: NSTextField { linkEditor.field }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        appearance = NSAppearance(named: .darkAqua)
        setAccessibilityLabel("텍스트 서식")
        addSubview(main)
        addSubview(rows)
        addSubview(linkEditor)
        errorLabel.font = .r6Font(ofSize: 12)
        errorLabel.textColor = NSColor(srgbRed: 1, green: 0.86, blue: 0.81, alpha: 1)
        errorLabel.backgroundColor = SelectionFormatSurface.fill
        errorLabel.drawsBackground = true
        errorLabel.alignment = .center
        errorLabel.lineBreakMode = .byTruncatingTail
        addSubview(errorLabel)
        toggle.imagePosition = .imageTrailing
        toggle.invoke = { [weak self] in self?.toggleRows() }
        main.addSubview(toggle)
        for (action, button) in tools {
            button.invoke = { [weak self] in
                if action == .link { self?.beginLink() }
                else { self?.onAction?(action) }
            }
            main.addSubview(button)
        }
        comment.invoke = { [weak self] in self?.onAction?(.comment) }
        main.addSubview(comment)
        for divider in dividers {
            divider.wantsLayer = true
            divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
            main.addSubview(divider)
        }
        rows.onSelect = { [weak self] in self?.onAction?(.row($0)) }
        linkEditor.onSubmit = { [weak self] in self?.submit($0) }
        linkEditor.onCancel = { [weak self] in self?.finishLink() }
        linkEditor.clearError = { [weak self] in
            guard let self, !errorLabel.stringValue.isEmpty else { return }
            errorLabel.stringValue = ""
            arrange()
        }
    }

    required init?(coder: NSCoder) { nil }

    func update(row: RowStyle?, states: [Action: NSControl.StateValue], disabled: [Action: String],
                link: String?, canComment: Bool) {
        href = link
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
                case .link where link != nil: help = "링크 편집"
                default: break
                }
            }
            button.toolTip = help ?? button.accessibilityLabel()
            button.setAccessibilityHelp(help)
        }
        comment.isHidden = !canComment
        dividers[1].isHidden = !canComment
        layoutButtons()
    }

    func place(in area: NSRect, target: NSRect, selection: NSRect, pinned: Bool) {
        placement = SelectionFormatPlacement(area: area, target: target, selection: selection,
                                            canComment: !comment.isHidden, pinned: pinned ? placement : nil)
        isHidden = placement == nil
        arrange()
    }

    func reset() {
        let notify = rowsOpen
        placement = nil
        expanded = false
        editingLink = false
        linkDraft = nil
        isHidden = true
        rows.clearCursor()
        linkField.abortEditing()
        linkField.stringValue = ""
        if notify { onRowsChange?(false) }
    }

    private func toggleRows() {
        expanded.toggle()
        rows.clearCursor()
        arrange()
        if rowsOpen { rows.begin() }
        onRowsChange?(rowsOpen)
    }

    @discardableResult
    func closeRows() -> Bool {
        guard rowsOpen else { return false }
        toggleRows()
        return true
    }

    func handle(_ event: NSEvent) -> Bool {
        guard rowsOpen, !isHidden,
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        if event.keyCode == 53 { return closeRows() }
        return rows.handle(event.keyCode)
    }

    func beginLink() {
        guard !isHidden, !editingLink, let button = tools.first(where: { $0.0 == .link })?.1,
              button.isEnabled else { return }
        editingLink = true
        errorLabel.stringValue = ""
        arrange()
        if expanded { onRowsChange?(false) }
        linkEditor.begin(linkDraft ?? href, canUnlink: canUnlink, detected: detectLink?())
    }

    // The owner calls reset() when the selection changes, including a pane switch.
    func suspendLink() {
        guard editingLink else { return }
        linkDraft = linkField.currentEditor()?.string ?? linkField.stringValue
        editingLink = false
        expanded = false
        rows.clearCursor()
        arrange()
    }

    private func submit(_ value: String?) {
        guard editingLink, let onLink else { return }
        if let error = onLink(value) {
            errorLabel.stringValue = error
            errorLabel.toolTip = error
            arrange()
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
        if rowsOpen { onRowsChange?(true) }
    }

    private func arrange() {
        guard let placement else { return }
        main.isHidden = editingLink
        linkEditor.isHidden = !editingLink
        rows.isHidden = !rowsOpen
        errorLabel.isHidden = !editingLink || errorLabel.stringValue.isEmpty
        let extra = rowsOpen ? SelectionFormatPlacement.menuHeight : (errorLabel.isHidden ? 0 : 24)
        let (base, extensionRect) = placement.frames(extra: extra, gap: rowsOpen ? 8 : 2)
        frame = extra > 0 ? base.union(extensionRect) : base
        main.frame = base.offsetBy(dx: -frame.minX, dy: -frame.minY)
        linkEditor.frame = main.frame
        let attached = extensionRect.offsetBy(dx: -frame.minX, dy: -frame.minY)
        if rowsOpen { rows.frame = attached }
        if !errorLabel.isHidden { errorLabel.frame = attached }
        layoutButtons()
        needsDisplay = true
    }

    private func layoutButtons() {
        guard let layout = placement?.controls else { return }
        assert(tools.count == SelectionFormatLayout.toolCount)
        let small = layout.compact
        toggle.title = small ? "행" : "행 서식"
        toggle.state = rowsOpen ? .on : .off
        toggle.setAccessibilityExpanded(rowsOpen)
        toggle.image = NSImage(systemSymbolName: rowsOpen ? "chevron.up" : "chevron.down", accessibilityDescription: nil)
        toggle.frame = layout.toggle
        comment.title = small ? "" : "댓글"
        comment.imagePosition = small ? .imageOnly : .imageLeading
        comment.frame = layout.comment
        dividers[0].frame = layout.leadingDivider
        dividers[1].frame = layout.trailingDivider
        for (index, entry) in tools.enumerated() {
            entry.1.frame = layout.tool(at: index)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard rowsOpen, let placement else { return }
        let x = main.frame.minX + toggle.frame.midX
        let y = placement.above ? rows.frame.minY : rows.frame.maxY
        let triangle = NSBezierPath()
        triangle.move(to: NSPoint(x: x - 7, y: y))
        triangle.line(to: NSPoint(x: x, y: y + (placement.above ? -6 : 6)))
        triangle.line(to: NSPoint(x: x + 7, y: y))
        SelectionFormatSurface.fill.setFill()
        triangle.fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}
