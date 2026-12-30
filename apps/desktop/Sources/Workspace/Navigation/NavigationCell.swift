import AppKit

/// A pin retains its type even if its original row is no longer available.
final class NavigationCell: NSTableCellView {
    static let key = NSUserInterfaceItemIdentifier("NavigationCell")
    let removeButton = ExplorerHeader.makeButton()
    private var onRemove: (() -> Void)?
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
        path.textColor = .padoSecondary
        path.font = .r6Font(ofSize: 11)
        icon.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        addSubview(icon)
        removeButton.image = NSImage(systemSymbolName: "minus", accessibilityDescription: nil)
        removeButton.toolTip = "즐겨찾기에서 삭제"
        removeButton.target = self
        removeButton.action = #selector(removeFavorite)
        addSubview(removeButton)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func removeFavorite() { onRemove?() }

    func showActions(_ visible: Bool) {
        removeButton.isHidden = !visible && !NSWorkspace.shared.isVoiceOverEnabled
        needsLayout = true
    }

    func show(_ item: SidebarDestination, current: Bool, onRemove: @escaping () -> Void) {
        self.onRemove = onRemove
        showActions(false)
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
        icon.contentTintColor = missing ? .systemOrange : current ? .padoInk : .padoSecondary
        name.font = .r6Font(ofSize: 13, weight: current ? .medium : .regular)
        name.textColor = missing ? .padoSecondary : .padoInk
        name.stringValue = item.title
        path.stringValue = item.pinSubtitle ?? item.path
        let fullName = item.path.isEmpty ? item.title : item.path + "  ›  " + item.title
        toolTip = fullName
        removeButton.setAccessibilityLabel(fullName + " 즐겨찾기에서 삭제")
        setAccessibilityLabel(kind + ", " + fullName + (current ? ", 현재 위치" : ""))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let size = SidebarLayout.iconSize
        icon.frame = NSRect(x: 0, y: bounds.midY - size / 2, width: size, height: size)
        let left = SidebarLayout.labelOffset
        removeButton.frame = NSRect(x: bounds.maxX - 22, y: bounds.midY - 11, width: 22, height: 22)
        let right = removeButton.isHidden ? bounds.maxX : removeButton.frame.minX
        let width = max(0, right - left - 3)
        let end = path.stringValue.isEmpty ? 0 : min(width * 0.4, path.intrinsicContentSize.width + 6)
        name.frame = NSRect(x: left, y: bounds.midY - 9, width: max(0, width - end - (end > 0 ? 6 : 0)), height: 18)
        path.frame = NSRect(x: left + width - end, y: bounds.midY - 8, width: end, height: 16)
    }
}
