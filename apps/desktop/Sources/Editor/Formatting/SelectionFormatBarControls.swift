import AppKit

/// Keep the editor as first responder while working with the selection.
final class SelectionFormatButton: WorkspaceButton {
    override var acceptsFirstResponder: Bool { false }
    private var hovered = false { didSet { needsDisplay = true } }
    var highlightedForKeys = false { didSet { needsDisplay = true } }
    var invoke: (() -> Void)?

    init(_ id: String, _ label: String, _ symbol: String? = nil, title: String = "") {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("selectionFormat." + id)
        toolTip = label
        setAccessibilityLabel(label)
        isBordered = false
        // Use the same inset shape for hover, press and selection.
        if let cell = cell as? NSButtonCell {
            cell.highlightsBy = []
            cell.showsStateBy = []
        }
        allowsMixedState = true
        self.title = title
        font = .r6Font(ofSize: 13)
        contentTintColor = .white
        if let symbol {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            symbolConfiguration = .init(pointSize: title.isEmpty ? 14 : 12, weight: .medium)
        }
        target = self
        action = #selector(performAction)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect,
                                                           .mouseEnteredAndExited], owner: self))
    }

    required init?(coder: NSCoder) { nil }
    @objc private func performAction() { if isEnabled { invoke?() } }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func draw(_ dirtyRect: NSRect) {
        let inset = SelectionFormatLayout.inset
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: 6, yRadius: 6)
        let active = state == .on
        if active || (isEnabled && (hovered || isHighlighted)) {
            let alpha = active ? (hovered ? 0.30 : 0.23) : (isHighlighted ? 0.23 : 0.14)
            NSColor.white.withAlphaComponent(alpha).setFill()
            shape.fill()
        }
        super.draw(dirtyRect)
        if state == .mixed {
            NSColor.white.setFill()
            NSRect(x: bounds.midX - 5, y: isFlipped ? bounds.maxY - 6 : 4, width: 10, height: 2).fill()
        }
        if highlightedForKeys {
            NSColor.selectedTextBackgroundColor.setStroke()
            shape.stroke()
        }
    }
}

class SelectionFormatSurface: NSView {
    static let fill = NSColor(white: 0.125, alpha: 1)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shadow = NSShadow()
        layer?.backgroundColor = Self.fill.cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(0.11).cgColor
        layer?.borderWidth = 0.5
        layer?.cornerRadius = 12
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 6
        layer?.shadowOffset = CGSize(width: 0, height: -3)
    }

    required init?(coder: NSCoder) { nil }
}

private final class FormatRowsGrid: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.14).setFill()
        for y: CGFloat in [35, 74] { NSRect(x: 0, y: y, width: bounds.width, height: 1).fill() }
    }
}

final class SelectionFormatRowMenu: SelectionFormatSurface {
    private let scroll = NSScrollView()
    private let grid = FormatRowsGrid()
    private var buttons = [SelectionFormatButton]()
    private weak var cursor: SelectionFormatButton? {
        didSet {
            oldValue?.highlightedForKeys = false
            cursor?.highlightedForKeys = true
            if let cursor { grid.scrollToVisible(cursor.frame) }
        }
    }
    var onSelect: ((RowStyle) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityLabel("행 서식")
        scroll.drawsBackground = false
        scroll.documentView = grid
        addSubview(scroll)
        let items: [(RowStyle, String, String?)] = [
            (.normal, "본문", "paragraphsign"), (.quote, "인용", "text.quote"),
            (.code, "코드 블록", "chevron.left.forwardslash.chevron.right"),
            (.heading1, "H1", nil), (.heading2, "H2", nil), (.heading3, "H3", nil),
            (.heading4, "H4", nil), (.heading5, "H5", nil), (.heading6, "H6", nil),
            (.numbered, "번호 목록", "list.number"), (.unchecked, "할 일", "square"),
            (.checked, "완료", "checkmark.square")
        ]
        for (style, title, symbol) in items {
            let label = symbol == nil ? "제목 \(style.rawValue)" : title
            let button = SelectionFormatButton("row.\(style.rawValue)", label, symbol, title: title)
            button.tag = style.rawValue
            button.invoke = { [weak self] in self?.onSelect?(style) }
            grid.addSubview(button)
            buttons.append(button)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        scroll.frame = bounds.insetBy(dx: 7, dy: min(7, max(0, (bounds.height - 32) / 2)))
        grid.frame.size = NSSize(width: scroll.contentSize.width, height: 110)
        for (index, button) in buttons.enumerated() {
            let heading = (3...8).contains(index)
            let width = grid.bounds.width / (heading ? 6 : 3)
            let start = heading ? 3 : index < 3 ? 0 : 9
            let slot = NSRect(x: CGFloat(index - start) * width, y: heading ? 39 : start == 0 ? 0 : 78,
                              width: width, height: SelectionFormatLayout.side)
            if heading {
                let side = min(width.rounded(.down), slot.height)
                button.frame = NSRect(x: (slot.midX - side / 2).rounded(), y: slot.midY - side / 2,
                                      width: side, height: side)
            } else {
                button.frame = slot
            }
            button.font = .r6Font(ofSize: bounds.width < 274 ? 12 : 13, weight: heading ? .semibold : .regular)
        }
    }

    func update(row: RowStyle?, disabled: [SelectionFormatBar.Action: String]) {
        for button in buttons {
            guard let style = RowStyle(rawValue: button.tag) else { continue }
            let reason = disabled[.row(style)]
            button.isEnabled = reason == nil
            button.toolTip = reason
            button.setAccessibilityHelp(reason)
            button.state = style == row ? .on : .off
        }
        if cursor?.isEnabled == false { cursor = nil }
    }

    private var current: SelectionFormatButton? {
        buttons.first { $0.state == .on && $0.isEnabled } ?? buttons.first(where: \.isEnabled)
    }

    func begin() {
        layoutSubtreeIfNeeded()
        if let current { grid.scrollToVisible(current.frame) }
    }

    func clearCursor() { cursor = nil }

    // The heading strip has twice as many columns as the rows on either side.
    func handle(_ key: UInt16) -> Bool {
        // A mixed selection may have no safe row conversion. Do not let
        // Return fall through to the editor and replace that selection.
        guard let start = cursor ?? current else { return key == 36 || key == 76 }
        switch key {
        case 36, 76:
            cursor = start
            start.performClick(nil)
        case 123...126:
            let horizontal = key == 123 || key == 124
            let direction: CGFloat = key == 123 || key == 126 ? -1 : 1
            var best: SelectionFormatButton?
            var score = CGFloat.infinity
            for next in buttons where next.isEnabled {
                let x = next.frame.midX - start.frame.midX
                let y = next.frame.midY - start.frame.midY
                let move = (horizontal ? x : y) * direction
                guard move > 0, !horizontal || y == 0 else { continue }
                let distance = move + (horizontal ? 0 : abs(x) * 0.7)
                if distance < score {
                    score = distance
                    best = next
                }
            }
            cursor = best ?? start
        default: return false
        }
        return true
    }
}
