import AppKit

/// A pin retains its type even if its original row is no longer available.
final class NavigationCell: NSTableCellView {
    static let key = NSUserInterfaceItemIdentifier("NavigationCell")
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let path = NSTextField(labelWithString: "")
    private var indent: CGFloat = 0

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
        addSubview(icon)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ item: SidebarDestination, mode: NavigationList.Mode, current: Bool) {
        let symbol: String
        let kind: String
        switch item.target {
        case .document:
            symbol = "doc.text"
            kind = "문서"
        case .branch:
            symbol = mode == .contents ? "circle.fill" : "arrow.triangle.branch"
            kind = "가지"
        }
        indent = CGFloat(min(item.depth, 6)) * 10
        let missing = item.documentID == nil
        icon.image = NSImage(systemSymbolName: missing ? "exclamationmark.triangle" : symbol,
                             accessibilityDescription: nil)
        icon.contentTintColor = missing ? .systemOrange : current ? .controlAccentColor : .secondaryLabelColor
        icon.symbolConfiguration = .init(pointSize: mode == .contents ? 5 : 13, weight: .regular)
        name.font = .systemFont(ofSize: 13, weight: current ? .semibold : .regular)
        name.textColor = missing ? .secondaryLabelColor : .labelColor
        name.stringValue = item.title
        path.stringValue = mode == .pins ? item.pinSubtitle ?? item.path : item.path
        let fullName = item.path.isEmpty ? item.title : item.path + "  ›  " + item.title
        toolTip = fullName
        setAccessibilityLabel(kind + ", " + fullName + (current ? ", 현재 위치" : ""))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let start = min(indent, bounds.width * 0.35)
        icon.frame = NSRect(x: start, y: bounds.midY - 9, width: 17, height: 18)
        let left = start + 23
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
