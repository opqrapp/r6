import AppKit

private final class CommandRows: NSView {
    override var isFlipped: Bool { true }
}

final class CommandPaletteResults: AppScrollView {
    private let rows = CommandRows()
    private let empty = NSTextField.r6Label("일치하는 명령이 없습니다.")
    private static let rowHeight: CGFloat = 32
    private(set) var buttons: [CommandChoice] = []
    private(set) var selection: CommandChoice?
    var onConfigure: ((DesktopCommand) -> Void)?
    var onChoose: ((DesktopCommand) -> Void)?
    var preferredHeight: CGFloat { CGFloat(max(1, min(buttons.count, 9))) * Self.rowHeight }

    init() {
        super.init(frame: .zero)
        hasVerticalScroller = true
        autohidesScrollers = true
        drawsBackground = false
        documentView = rows
        setAccessibilityLabel("명령 검색 결과")
        empty.alignment = .center
        empty.textColor = .padoSecondary
        rows.addSubview(empty)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ matches: [DesktopCommand]) {
        buttons.forEach { $0.removeFromSuperview() }
        buttons = matches.map { command in
            let button = CommandChoice(command)
            button.onConfigure = { [weak self] command in self?.onConfigure?(command) }
            button.target = self
            button.action = #selector(choose(_:))
            rows.addSubview(button)
            return button
        }
        empty.isHidden = !matches.isEmpty
        selection = buttons.first
        selection?.selected = true
        rows.scroll(.zero)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = CGFloat(max(1, buttons.count)) * Self.rowHeight
        rows.setFrameSize(NSSize(width: contentSize.width, height: height))
        for (index, button) in buttons.enumerated() {
            button.frame = NSRect(x: 0, y: CGFloat(index) * Self.rowHeight,
                                  width: rows.bounds.width, height: Self.rowHeight)
        }
        empty.frame = NSRect(x: 0, y: 7, width: rows.bounds.width, height: 19)
    }

    func step(forward: Bool) {
        guard let current = selection, let index = buttons.firstIndex(of: current) else { return }
        guard forward ? index != buttons.indices.last : index != buttons.startIndex else { return }
        let next = buttons[forward ? buttons.index(after: index) : buttons.index(before: index)]
        current.selected = false
        next.selected = true
        selection = next
        rows.scrollToVisible(next.frame)
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: next.command.toolTip, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    @objc private func choose(_ sender: CommandChoice) {
        guard sender.superview === rows else { return }
        onChoose?(sender.command)
    }
}

final class CommandChoice: WorkspaceButton {
    let command: DesktopCommand
    let configure = ExplorerHeader.makeButton()
    var onConfigure: ((DesktopCommand) -> Void)?
    private var hovered = false

    override var acceptsFirstResponder: Bool { false }
    var selected = false {
        didSet {
            configure.isHidden = !selected && !hovered
            setAccessibilitySelected(selected)
            needsDisplay = true
        }
    }

    init(_ command: DesktopCommand) {
        self.command = command
        super.init(frame: .zero)
        isBordered = false
        identifier = NSUserInterfaceItemIdentifier(command.id)
        if !command.alternateShortcuts.isEmpty { toolTip = command.shortcutLabel }
        configure.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        configure.symbolConfiguration = .init(pointSize: 13, weight: .regular)
        configure.toolTip = "단축키 구성…"
        configure.setAccessibilityLabel(command.title + " 단축키 구성")
        configure.target = self
        configure.action = #selector(configureShortcut)
        configure.isHidden = true
        addSubview(configure)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.inVisibleRect, .mouseEnteredAndExited,
                                                               .activeInKeyWindow], owner: self, userInfo: nil))
        setAccessibilityLabel([command.category, command.toolTip].filter { !$0.isEmpty }.joined(separator: " · "))
    }

    required init?(coder: NSCoder) { nil }

    @objc private func configureShortcut() { onConfigure?(command) }

    override func layout() {
        super.layout()
        configure.frame = NSRect(x: bounds.maxX - 32, y: 2, width: 28, height: 28)
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        configure.isHidden = false
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        configure.isHidden = !selected
    }

    override func draw(_ dirtyRect: NSRect) {
        if selected || isHighlighted {
            (isHighlighted ? NSColor.padoTabCloseHover : .padoSelection).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
        let key = command.shortcutLabel as NSString
        let keyStyle: [NSAttributedString.Key: Any] = [.font: NSFont.r6Font(ofSize: 12), .foregroundColor: NSColor.padoSecondary]
        let size = key.size(withAttributes: keyStyle)
        let width = min(ceil(size.width) + 1, floor(bounds.width * 0.42))
        let x = bounds.maxX - width - 38
        let keyRect = NSRect(x: x, y: bounds.midY - size.height / 2, width: width, height: ceil(size.height) + 1)
        key.draw(with: keyRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: keyStyle)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let font = NSFont.r6Font(ofSize: 13, weight: selected ? .medium : .regular)
        let rect = NSRect(x: 12, y: bounds.midY - 9, width: max(0, x - 24), height: 19)
        let label = NSMutableAttributedString(string: command.title, attributes: [
            .font: font, .foregroundColor: NSColor.padoInk, .paragraphStyle: style
        ])
        if !command.category.isEmpty {
            label.append(NSAttributedString(string: "   " + command.category, attributes: [
                .font: NSFont.r6Font(ofSize: 11), .foregroundColor: NSColor.padoSecondary, .paragraphStyle: style
            ]))
        }
        label.draw(in: rect)
    }
}
