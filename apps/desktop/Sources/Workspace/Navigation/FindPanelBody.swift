import AppKit

/// The same viewport holds either saved queries or occurrences. Neither takes focus while stepping.
final class FindPanelBody: NSView {
    let scroll = AppScrollView()
    let list = FindList()
    let history = FindHistoryList()
    let message = NSTextField(wrappingLabelWithString: "")
    let recovery = ExplorerHeader.makeButton()
    private var action: FindRecovery?
    weak var find: FindPanel? {
        didSet {
            list.find = find
            history.find = find
        }
    }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        scroll.contentView.postsBoundsChangedNotifications = true
        message.font = .r6Font(ofSize: 12)
        message.textColor = .secondaryLabelColor
        message.maximumNumberOfLines = 3
        recovery.font = .r6Font(ofSize: 12, weight: .semibold)
        recovery.contentTintColor = .controlAccentColor
        recovery.alignment = .left
        recovery.cell?.lineBreakMode = .byTruncatingTail
        recovery.imagePosition = .noImage
        recovery.target = self
        recovery.action = #selector(recover)
        for view in [scroll, message, recovery] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    func show(history entries: FindHistory) {
        scroll.documentView = history
        history.show(entries)
        needsLayout = true
    }

    func showResults() {
        if scroll.documentView !== list { scroll.documentView = list }
        needsLayout = true
    }

    func status(_ text: String, failed: Bool, action: FindRecovery?) {
        message.stringValue = text
        message.toolTip = text
        message.isHidden = text.isEmpty
        message.textColor = failed ? .systemRed : .secondaryLabelColor
        self.action = action
        recovery.isHidden = action == nil
        recovery.title = action?.rawValue ?? ""
        recovery.setAccessibilityLabel(recovery.title)
        needsLayout = true
    }

    @objc private func recover() {
        if let action { find?.recover(action) }
    }

    override func layout() {
        super.layout()
        guard let table = scroll.documentView as? NSTableView else { return }
        let content = FindLayout.row(width: bounds.width, top: 0)
        // In a short split keep the action or a result reachable even when a warning wraps.
        let rowSpace = table.numberOfRows > 0 ? table.rowHeight : 0
        let button = recovery.isHidden ? 0 : min(bounds.height, FindLayout.button)
        let room = max(0, bounds.height - button - rowSpace)
        let measure = NSRect(x: 0, y: 0, width: content.width, height: CGFloat.greatestFiniteMagnitude)
        let measured = message.isHidden ? 0 : ceil(message.cell?.cellSize(forBounds: measure).height ?? 0)
        let height = min(room, measured)
        let gap = message.isHidden ? 0 : min(room - height, FindLayout.gap)
        message.frame = NSRect(x: content.minX, y: 0, width: content.width, height: height)
        recovery.frame = NSRect(x: content.minX, y: height + gap, width: content.width, height: button)
        let top = recovery.frame.maxY
        let available = max(0, bounds.height - top)
        let row = table.selectedRow
        let visible = row >= 0 && scroll.documentVisibleRect.intersects(table.rect(ofRow: row))
        scroll.frame = NSRect(x: 0, y: top, width: bounds.width, height: available)
        table.sizeLastColumnToFit()
        if visible { table.scrollRowToVisible(row) }
    }
}
