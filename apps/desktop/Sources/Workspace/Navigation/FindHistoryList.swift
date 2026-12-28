import AppKit

/// History entries only restore a query. Opening a document always requires a result.
final class FindHistoryList: FindTable, NSTableViewDataSource, NSTableViewDelegate {
    weak var find: FindPanel?
    private enum Row {
        case heading(String)
        case query(FindSearch, pinned: Bool)
    }
    private var rows: [Row] = []

    init() {
        super.init(columnID: "history", height: 27)
        dataSource = self
        delegate = self
        target = self
        action = #selector(clicked)
        setAccessibilityLabel("고정한 검색과 최근 검색")
    }

    required init?(coder: NSCoder) { nil }

    func show(_ history: FindHistory) {
        rows = []
        if !history.pins.isEmpty {
            rows.append(.heading("고정한 검색"))
            rows += history.pins.map { .query($0, pinned: true) }
        }
        if !history.recent.isEmpty {
            rows.append(.heading("최근 검색"))
            rows += history.recent.map { .query($0, pinned: false) }
        }
        deselectAll(nil)
        reloadData()
        scroll(.zero)
    }

    private func query(_ row: Int) -> FindSearch? {
        guard rows.indices.contains(row), case .query(let search, _) = rows[row] else { return nil }
        return search
    }

    func step(_ delta: Int) {
        guard delta == 1 || delta == -1 else { return }
        let indices = rows.indices.filter { query($0) != nil }
        let next = delta == 1 ? indices.first { $0 > selectedRow } : indices.last { $0 < selectedRow }
        guard let next else { return }
        selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        scrollRowToVisible(next)
    }

    func activate() {
        if let search = query(selectedRow) { find?.restore(search) }
    }

    @objc private func clicked() {
        guard let search = query(clickedRow) else { return }
        find?.restore(search)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: activate()
        case 53: find?.panel?.cancel()
        default: super.keyDown(with: event)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { query(row) != nil }
    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        guard column == 0, rows.indices.contains(row), case .heading = rows[row] else { return frame }
        // The label has a two-point text inset; the borderless scope button above it has none.
        frame.origin.x -= 2
        frame.size.width += 2
        return frame
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .heading(let title):
            return FindHistoryCell(heading: title)
        case .query(let entry, let pinned):
            return FindHistoryCell(entry, pinned: pinned)
        }
    }
}

private final class FindHistoryCell: NSTableCellView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let summary = NSTextField(labelWithString: "")
    private var regular = ""
    private var compact = ""
    private var regularWidth: CGFloat = 0
    override var isFlipped: Bool { true }

    init(heading: String) {
        super.init(frame: .zero)
        title.stringValue = heading
        title.alignment = .left
        title.font = .r6Font(ofSize: 11, weight: .semibold)
        title.textColor = .secondaryLabelColor
        title.maximumNumberOfLines = 1
        addSubview(title)
    }

    init(_ entry: FindSearch, pinned: Bool) {
        super.init(frame: .zero)
        icon.image = NSImage(systemSymbolName: pinned ? "pin.fill" : "clock", accessibilityDescription: nil)
        icon.imageAlignment = .alignLeft
        icon.contentTintColor = pinned ? .controlAccentColor : .secondaryLabelColor
        icon.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        title.stringValue = entry.query.components(separatedBy: .newlines).joined(separator: "↵")
        title.font = .r6Font(ofSize: 13)
        title.alignment = .left
        title.maximumNumberOfLines = 1
        title.lineBreakMode = .byTruncatingMiddle
        addSubview(icon)
        addSubview(title)
        if entry.currentOnly || entry.hasFilters {
            var tags = [String]()
            if entry.targetType != .all { tags.append(entry.targetType.rawValue) }
            if entry.options.matchCase { tags.append("Aa") }
            if entry.options.wholeWord { tags.append("단어") }
            if entry.options.regex { tags.append(".*") }
            regular = ((entry.currentOnly ? ["현재 문서"] : []) + tags).joined(separator: " · ")
            compact = ((entry.currentOnly ? ["문서"] : []) + tags).joined(separator: " ")
            summary.stringValue = regular
            summary.font = .r6Font(ofSize: 10)
            summary.textColor = .secondaryLabelColor
            summary.alignment = .right
            summary.maximumNumberOfLines = 1
            summary.lineBreakMode = .byTruncatingMiddle
            regularWidth = ceil(summary.intrinsicContentSize.width)
            addSubview(summary)
        }
        toolTip = entry.query + " · " + entry.summary
        setAccessibilityLabel(toolTip)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let size = FindLayout.icon
        let left = icon.superview == nil ? 0 : size + FindLayout.gap
        let width = max(0, bounds.width - left)
        let titleHeight = ceil(title.intrinsicContentSize.height)
        let y = floor((bounds.height - titleHeight) / 2)
        icon.frame = NSRect(x: 0, y: floor(bounds.midY - size / 2), width: size, height: size)
        guard summary.superview != nil else {
            title.frame = NSRect(x: left, y: y, width: width, height: titleHeight)
            return
        }

        let available = max(0, width - FindLayout.gap)
        let budget = max(floor(available * 0.45), available - ceil(title.intrinsicContentSize.width))
        let conditions = regularWidth <= budget ? regular : compact
        if summary.stringValue != conditions { summary.stringValue = conditions }
        let summaryWidth = min(budget, ceil(summary.intrinsicContentSize.width))
        title.frame = NSRect(x: left, y: y, width: available - summaryWidth, height: titleHeight)
        summary.setFrameSize(NSSize(width: summaryWidth, height: ceil(summary.intrinsicContentSize.height)))
        let baseline = y + title.firstBaselineOffsetFromTop
        summary.setFrameOrigin(NSPoint(x: bounds.maxX - summaryWidth, y: baseline - summary.firstBaselineOffsetFromTop))
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if icon.superview != nil { addCursorRect(visibleRect, cursor: .pointingHand) }
    }
}
