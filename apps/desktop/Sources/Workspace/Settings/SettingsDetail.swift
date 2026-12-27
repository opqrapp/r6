import AppKit

/// The detail button is a single target, including the trailing disclosure arrow.
final class SettingsDetailButton: WorkspaceButton {
    private let chevron = NSImageView()
    private var hovered = false {
        didSet { needsDisplay = true }
    }
    var expanded = false {
        didSet {
            setAccessibilityExpanded(expanded)
            contentTintColor = expanded ? .controlAccentColor : .labelColor
            needsDisplay = true
        }
    }

    init(_ title: String, symbol: String) {
        super.init(frame: .zero)
        self.title = title
        alignment = .left
        isBordered = false
        imagePosition = .imageLeading
        imageHugsTitle = true
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        symbolConfiguration = .init(pointSize: 13, weight: .regular)
        contentTintColor = .labelColor
        chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
        chevron.symbolConfiguration = .init(pointSize: 10, weight: .medium)
        chevron.contentTintColor = .secondaryLabelColor
        chevron.setAccessibilityElement(false)
        addSubview(chevron)
        setAccessibilityLabel(title)
        setAccessibilityHelp("상세 설정 열기")
        setAccessibilityExpanded(false)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.inVisibleRect, .activeInKeyWindow,
            .mouseEnteredAndExited], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        chevron.frame = NSRect(x: bounds.maxX - 26, y: bounds.midY - 7, width: 14, height: 14)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func viewDidHide() {
        hovered = false
        super.viewDidHide()
    }

    // The default button mask follows the icon before the cell's custom inset.
    override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 6, dy: 0) }

    private var rowShape: NSBezierPath {
        NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 5, yRadius: 5)
    }

    override func drawFocusRingMask() {
        rowShape.fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        if expanded || hovered {
            let color = expanded ? NSColor.controlAccentColor : .labelColor
            color.withAlphaComponent(expanded ? 0.14 : 0.06).setFill()
            rowShape.fill()
        }
        // Use the entire row as the popover anchor, but align the icon with the checkboxes.
        let leading = SidebarLayout.leading - 2
        let content = NSRect(x: leading, y: 0, width: max(0, chevron.frame.minX - leading), height: bounds.height)
        cell?.draw(withFrame: content, in: self)
    }
}

final class SettingsDetail: NSViewController {
    let body: NSView
    private weak var popover: NSPopover?

    init(_ title: String, body: NSView, popover: NSPopover) {
        self.body = body
        self.popover = popover
        super.init(nibName: nil, bundle: nil)
        let width = body.frame.width + 32
        let top = body.frame.height + 26
        view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: top + 38))
        view.setAccessibilityLabel(title)
        body.frame.origin = NSPoint(x: 16, y: 14)
        view.addSubview(body)

        let label = NSTextField.r6Label(title)
        label.font = .r6Font(ofSize: 13, weight: .semibold)
        label.frame = NSRect(x: 16, y: top + 9, width: width - 54, height: 18)
        let close = ExplorerHeader.makeButton()
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        close.setAccessibilityLabel("닫기")
        close.toolTip = "닫기 (Esc)"
        close.target = self
        close.action = #selector(cancelOperation(_:))
        close.frame = NSRect(x: width - 35, y: top + 5, width: 28, height: 28)
        let separator = NSBox()
        separator.boxType = .separator
        separator.frame = NSRect(x: 0, y: top, width: width, height: 1)
        for item in [label, close, separator] { view.addSubview(item) }
    }

    required init?(coder: NSCoder) { nil }

    override func cancelOperation(_ sender: Any?) { popover?.performClose(sender) }
}
