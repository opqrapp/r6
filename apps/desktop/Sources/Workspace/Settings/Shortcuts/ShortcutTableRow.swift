import AppKit

final class ShortcutTableRow: NSTableRowView {
    private var hovering = false
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override var isSelected: Bool {
        didSet { refreshButton() }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.inVisibleRect, .mouseEnteredAndExited,
                                                               .activeInKeyWindow], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override func prepareForReuse() {
        super.prepareForReuse()
        hovering = false
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        refreshButton()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        refreshButton()
    }

    func restoreHover() {
        // A filtered or recycled row can appear under a stationary pointer.
        if let window, window.isKeyWindow {
            hovering = visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        } else {
            hovering = false
        }
        refreshButton()
    }

    private func refreshButton() {
        if numberOfColumns > 0, let cell = view(atColumn: 0) as? ShortcutEditCell {
            cell.button.isHidden = !cell.button.isEnabled || (!isSelected && !hovering)
        }
        needsDisplay = true
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        if hovering && !isSelected {
            NSColor.padoInk.withAlphaComponent(0.06).setFill()
            bounds.fill()
        }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.padoSelection.setFill()
        bounds.fill()
        if isEmphasized {
            NSColor.controlAccentColor.setStroke()
            NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
        }
    }
}

final class ShortcutEditCell: NSTableCellView {
    let button = ExplorerHeader.makeButton()
    private weak var owner: ShortcutTable?
    private var command: DesktopCommand?

    init() {
        super.init(frame: .zero)
        button.target = self
        button.action = #selector(edit)
        button.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        addSubview(button)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ command: DesktopCommand, in owner: ShortcutTable) {
        self.owner = owner
        self.command = command
        let adding = command.shortcut == nil
        button.image = NSImage(systemSymbolName: adding ? "plus" : "pencil", accessibilityDescription: nil)
        button.toolTip = adding ? "단축키 추가 (Return)" : "단축키 변경 (Return)"
        button.setAccessibilityLabel(command.title + (adding ? " 단축키 추가" : " 단축키 변경"))
        button.isEnabled = owner.center.isConfigurable(command.id)
        button.isHidden = true
    }

    override func layout() {
        super.layout()
        button.frame = NSRect(x: bounds.midX - 14, y: bounds.midY - 12, width: 28, height: 24)
    }

    @objc private func edit() {
        if let command { owner?.editAfterClick(command) }
    }
}

final class ShortcutKeyCell: NSTableCellView {
    private let keys = ShortcutKeycaps(frame: .zero)

    init() {
        super.init(frame: .zero)
        addSubview(keys)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ shortcut: CommandShortcut?) {
        keys.show(shortcut)
        toolTip = shortcut?.label ?? "단축키 없음"
        setAccessibilityLabel(toolTip)
    }

    override func layout() {
        super.layout()
        keys.frame = NSRect(x: 5, y: bounds.midY - 10, width: max(0, bounds.width - 10), height: 20)
    }
}

final class ShortcutTextCell: NSTableCellView {
    private let name = NSTextField.r6Label("")
    private let detail = NSTextField.r6Label("")
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        name.font = .r6Font(ofSize: 13)
        detail.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        detail.textColor = .secondaryLabelColor
        for label in [name, detail] {
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
    }

    required init?(coder: NSCoder) { nil }

    func show(_ text: String, id: String? = nil, showsID: Bool = false) {
        name.stringValue = text
        detail.isHidden = !showsID
        detail.stringValue = id ?? ""
        toolTip = id.map { "\(text) (\($0))" } ?? text
        setAccessibilityLabel(toolTip)
        needsLayout = true
    }

    func showCondition(_ command: DesktopCommand, draft: String?) {
        let value = draft.map { "초안 · " + $0 } ?? command.when
        show(value)
        name.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        name.textColor = draft == nil ? .secondaryLabelColor : .controlAccentColor
        setAccessibilityLabel(value.isEmpty ? "조건 없음" : "when 조건 " + value)
    }

    override func layout() {
        super.layout()
        let width = max(0, bounds.width - 10)
        name.frame = NSRect(x: 5, y: detail.isHidden ? bounds.midY - 9 : 2, width: width, height: 18)
        detail.frame = NSRect(x: 5, y: 21, width: width, height: 16)
    }
}
