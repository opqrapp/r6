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
        alignment = .center
        font = .r6Font(ofSize: 13)
        contentTintColor = .labelColor
        imageScaling = .scaleProportionallyDown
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

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        // Image controls still use an opaque dark surface in either appearance.
        if superview is SelectionFormatSurface { contentTintColor = .white }
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func draw(_ dirtyRect: NSRect) {
        let inset = SelectionFormatLayout.inset
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: 6, yRadius: 6)
        let active = state == .on
        if active || (isEnabled && (hovered || isHighlighted)) {
            let alpha = active ? (hovered ? 0.30 : 0.23) : (isHighlighted ? 0.23 : 0.14)
            (contentTintColor ?? .labelColor).withAlphaComponent(alpha).setFill()
            shape.fill()
        }
        if imagePosition == .imageOnly {
            // Keep wide symbols, including inline code, clear of the highlight edges.
            let padding = min(7, floor(min(bounds.width, bounds.height) / 5))
            cell?.draw(withFrame: bounds.insetBy(dx: padding, dy: padding), in: self)
        } else {
            super.draw(dirtyRect)
        }
        if state == .mixed {
            (contentTintColor ?? .labelColor).setFill()
            NSRect(x: bounds.midX - 5, y: isFlipped ? bounds.maxY - 6 : 4, width: 10, height: 2).fill()
        }
        if highlightedForKeys {
            NSColor.selectedTextBackgroundColor.setStroke()
            shape.stroke()
        }
    }
}

extension SelectionFormatButton {
    static let rowsCollapsed = rowMenuIcon(expanded: false)
    static let rowsExpanded = rowMenuIcon(expanded: true)

    private static func rowMenuIcon(expanded: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 30, height: 18), flipped: false) { _ in
            let path = NSBezierPath()
            path.lineWidth = 1.5
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            // A capital T embedded in the first three lines of a paragraph.
            path.move(to: NSPoint(x: 1, y: 13))
            path.line(to: NSPoint(x: 1, y: 15))
            path.line(to: NSPoint(x: 9, y: 15))
            path.line(to: NSPoint(x: 9, y: 13))
            path.move(to: NSPoint(x: 5, y: 15))
            path.line(to: NSPoint(x: 5, y: 7))
            path.move(to: NSPoint(x: 3, y: 7))
            path.line(to: NSPoint(x: 7, y: 7))
            for y: CGFloat in [15, 11, 7, 3] {
                path.move(to: NSPoint(x: y == 3 ? 1 : 12, y: y))
                path.line(to: NSPoint(x: 17, y: y))
            }
            path.move(to: NSPoint(x: 22, y: expanded ? 7 : 11))
            path.line(to: NSPoint(x: 25.5, y: expanded ? 11 : 7))
            path.line(to: NSPoint(x: 29, y: expanded ? 7 : 11))
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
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

/// Clip the material independently so the outer shadow can extend past the corners.
class SelectionFormatPopoverSurface: NSView {
    private let backdrop = NSVisualEffectView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shadow = NSShadow()
        layer?.shadowOpacity = 0.14
        layer?.shadowRadius = 6
        layer?.shadowOffset = CGSize(width: 0, height: -2)

        backdrop.frame = bounds
        backdrop.autoresizingMask = [.width, .height]
        backdrop.material = .popover
        backdrop.blendingMode = .withinWindow
        backdrop.wantsLayer = true
        backdrop.layer?.cornerCurve = .continuous
        backdrop.layer?.cornerRadius = 14
        backdrop.layer?.masksToBounds = true
        backdrop.layer?.borderWidth = 0.5
        backdrop.layer?.borderColor = NSColor.separatorColor.cgColor
        addSubview(backdrop)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            backdrop.layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }
}

final class SelectionFormatRowMenu: NSView {
    static let stride = SelectionFormatLayout.side + 7
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        for y in [Self.stride, 2 * Self.stride] {
            NSRect(x: 0, y: y - 4, width: bounds.width, height: 1).fill()
        }
    }

    private var buttons = [SelectionFormatButton]()
    private weak var cursor: SelectionFormatButton? {
        didSet {
            oldValue?.highlightedForKeys = false
            cursor?.highlightedForKeys = true
        }
    }
    var onSelect: ((RowStyle) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityLabel("행 서식")
        let groups: [[(RowStyle, String, String?)]] = [
            [(.normal, "본문", "paragraphsign"), (.quote, "인용", "text.quote"),
             (.code, "코드 블록", "curlybraces.square")],
            [(.heading1, "H1", nil), (.heading2, "H2", nil), (.heading3, "H3", nil),
             (.heading4, "H4", nil), (.heading5, "H5", nil), (.heading6, "H6", nil)],
            [(.numbered, "번호 목록", "list.number"), (.unchecked, "할 일", "square"),
             (.checked, "완료", "checkmark.square")]
        ]
        // SettingsDetail adds its own margins. Fit the body to the widest button group.
        var extent = NSRect.null
        let side = SelectionFormatLayout.side
        for (index, group) in groups.enumerated() {
            var x: CGFloat = 0
            for (style, title, symbol) in group {
                let label = symbol == nil ? "제목 \(style.rawValue)" : title
                let button = SelectionFormatButton("row.\(style.rawValue)", label, symbol, title: title)
                button.imageHugsTitle = true
                button.tag = style.rawValue
                button.invoke = { [weak self] in self?.onSelect?(style) }
                if symbol == nil { button.font = .r6Font(ofSize: 13, weight: .semibold) }
                let width = symbol == nil ? side : max(side, ceil(button.intrinsicContentSize.width) + 16)
                button.frame = NSRect(x: x, y: CGFloat(index) * Self.stride, width: width, height: side)
                addSubview(button)
                buttons.append(button)
                extent = extent.union(button.frame)
                x = button.frame.maxX
            }
        }
        self.frame.size = extent.size
    }

    required init?(coder: NSCoder) { nil }

    func update(row: RowStyle?, disabled: [SelectionFormatBar.Action: String]) {
        for button in buttons {
            guard let style = RowStyle(rawValue: button.tag) else { continue }
            let reason = disabled[.row(style)]
            button.isEnabled = reason == nil
            button.toolTip = reason ?? button.accessibilityLabel()
            button.setAccessibilityHelp(reason)
            button.state = style == row ? .on : .off
            button.contentTintColor = style == row ? .controlAccentColor : .labelColor
        }
        if cursor?.isEnabled == false { cursor = nil }
    }

    func configureShortcut(_ button: SelectionFormatButton, for style: RowStyle) {
        guard let item = buttons.first(where: { $0.tag == style.rawValue }) else {
            preconditionFailure("Missing row style in menu")
        }
        let id = NSUserInterfaceItemIdentifier("selectionFormat.recent.\(style.rawValue)")
        if button.identifier != id {
            button.identifier = id
            button.setAccessibilityLabel(item.accessibilityLabel())
            let useTitle = item.image == nil || style == .quote || style == .normal
            button.title = useTitle ? item.title : ""
            button.font = .r6Font(ofSize: style == .quote || style == .normal ? 12 : 13, weight: .semibold)
            button.image = useTitle ? nil : item.image
            button.imagePosition = useTitle ? .noImage : .imageOnly
            button.symbolConfiguration = .init(pointSize: 14, weight: .medium)
        }
        button.state = item.state
        button.contentTintColor = item.contentTintColor
        button.isEnabled = item.isEnabled
        button.toolTip = item.toolTip
        button.setAccessibilityHelp(item.accessibilityHelp())
    }

    private var current: SelectionFormatButton? {
        buttons.first { $0.state == .on && $0.isEnabled } ?? buttons.first(where: \.isEnabled)
    }

    func clearCursor() { cursor = nil }

    // Prefer the adjacent row, then the nearest button within that row.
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
            var score = (CGFloat.infinity, CGFloat.infinity)
            for next in buttons where next.isEnabled {
                let x = next.frame.midX - start.frame.midX
                let y = next.frame.midY - start.frame.midY
                let move = (horizontal ? x : y) * direction
                guard move > 0, !horizontal || y == 0 else { continue }
                let distance = (move, abs(x))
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
