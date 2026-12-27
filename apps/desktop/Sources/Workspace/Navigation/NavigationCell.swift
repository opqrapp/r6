import AppKit

/// A pin retains its type even if its original row is no longer available.
final class NavigationCell: NSTableCellView {
    static let key = NSUserInterfaceItemIdentifier("NavigationCell")
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let path = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = Self.key
        for label in [name, path] {
            label.maximumNumberOfLines = 1
            label.lineBreakMode = label === name ? .byTruncatingTail : .byTruncatingHead
            addSubview(label)
        }
        path.textColor = .secondaryLabelColor
        path.font = .systemFont(ofSize: 11)
        icon.symbolConfiguration = .init(pointSize: 13, weight: .regular)
        addSubview(icon)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ item: SidebarDestination, current: Bool) {
        let symbol: String
        let kind: String
        switch item.target {
        case .document:
            symbol = "doc.text"
            kind = "문서"
        case .branch:
            symbol = "arrow.triangle.branch"
            kind = "가지"
        }
        let missing = item.documentID == nil
        icon.image = NSImage(systemSymbolName: missing ? "exclamationmark.triangle" : symbol,
                             accessibilityDescription: nil)
        icon.contentTintColor = missing ? .systemOrange : current ? .controlAccentColor : .secondaryLabelColor
        name.font = .systemFont(ofSize: 13, weight: current ? .semibold : .regular)
        name.textColor = missing ? .secondaryLabelColor : .labelColor
        name.stringValue = item.title
        path.stringValue = item.pinSubtitle ?? item.path
        let fullName = item.path.isEmpty ? item.title : item.path + "  ›  " + item.title
        toolTip = fullName
        setAccessibilityLabel(kind + ", " + fullName + (current ? ", 현재 위치" : ""))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let size = SidebarLayout.iconSize
        icon.frame = NSRect(x: 0, y: bounds.midY - size / 2, width: size, height: size)
        let left = SidebarLayout.labelOffset
        let width = max(0, bounds.width - left - 3)
        let twoLines = !path.stringValue.isEmpty && bounds.height >= 36
        if twoLines {
            name.frame = NSRect(x: left, y: bounds.midY, width: width, height: 18)
            path.frame = NSRect(x: left, y: bounds.midY - 16, width: width, height: 16)
        } else {
            let end = path.stringValue.isEmpty ? 0 : min(width * 0.46, path.intrinsicContentSize.width + 6)
            name.frame = NSRect(x: left, y: bounds.midY - 9,
                                width: max(0, width - end - (end > 0 ? 6 : 0)), height: 18)
            path.frame = NSRect(x: left + width - end, y: bounds.midY - 8, width: end, height: 16)
        }
    }
}
