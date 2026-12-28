import AppKit

/// A selection identifies one occurrence, even when several hits belong to the same row.
final class FindList: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    weak var find: FindPanel?
    private(set) var items: [FindHit] = []
    var selected: FindHit? { items.indices.contains(selectedRow) ? items[selectedRow] : nil }
    private var labels = [String: String]()

    init() {
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("passage"))
        column.minWidth = 0
        column.resizingMask = .autoresizingMask
        addTableColumn(column)
        headerView = nil
        style = .inset
        rowHeight = 27
        backgroundColor = .clear
        intercellSpacing = .zero
        allowsEmptySelection = true
        dataSource = self
        delegate = self
        target = self
        action = #selector(clicked)
        setAccessibilityLabel("검색 결과")
    }

    required init?(coder: NSCoder) { nil }

    func show(_ hits: [FindHit], keeping id: FindHit.ID?) {
        items = hits
        labels = Self.pathLabels(hits)
        reloadData()
        if let id, let row = hits.firstIndex(where: { $0.id == id }) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else {
            deselectAll(nil)
        }
        window?.invalidateCursorRects(for: self)
    }

    /// Neighbors in reversed path order give the longest shared suffix on either side.
    private static func pathLabels(_ hits: [FindHit]) -> [String: String] {
        let paths = Set(hits.lazy.map { $0.item.path })
        let ordered = paths.map { path in
            (path: path, parts: Array(path.components(separatedBy: " › ").reversed()))
        }.sorted { $0.parts.lexicographicallyPrecedes($1.parts) }
        var labels = [String: String]()
        var previous = 0
        for (index, item) in ordered.enumerated() {
            let next = ordered.index(after: index)
            let shared = next == ordered.endIndex ? 0 :
                zip(item.parts, ordered[next].parts).prefix { $0.0 == $0.1 }.count
            let depth = max(previous, shared) + 1
            labels[item.path] = item.parts.prefix(depth).reversed().joined(separator: " › ")
            previous = shared
        }
        return labels
    }

    func select(_ row: Int, preview: Bool = true) {
        guard items.indices.contains(row) else { return }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        scrollRowToVisible(row)
        if preview { find?.followSelection() }
    }

    func activate() { find?.activate() }

    @objc private func clicked() {
        guard items.indices.contains(clickedRow) else { return }
        let id = items[clickedRow].id
        // AppKit finishes assigning table focus after the mouse action.
        Task { @MainActor [weak self] in
            guard let self, self.selected?.id == id else { return }
            self.activate()
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: activate()
        case 53: find?.panel?.cancel()
        case 125: find?.step(1)
        case 126: find?.step(-1)
        default: super.keyDown(with: event)
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard numberOfRows > 0 else { return }
        let rows = rect(ofRow: 0).union(rect(ofRow: numberOfRows - 1)).intersection(visibleRect)
        if !rows.isEmpty { addCursorRect(rows, cursor: .pointingHand) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard items.indices.contains(row) else { return nil }
        let cell = makeView(withIdentifier: FindCell.key, owner: self) as? FindCell ?? FindCell()
        let hit = items[row]
        cell.show(hit, label: labels[hit.item.path] ?? hit.item.path)
        return cell
    }
}

private final class FindCell: NSTableCellView {
    static let key = NSUserInterfaceItemIdentifier("FindCell")
    private let icon = NSImageView()
    private let passage = NSTextField(labelWithString: "")
    private let path = NSTextField(labelWithString: "")
    private var full = NSAttributedString(string: "")
    private var compact = NSAttributedString(string: "")

    init() {
        super.init(frame: .zero)
        identifier = Self.key
        for label in [passage, path] {
            label.maximumNumberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        path.lineBreakMode = .byTruncatingMiddle
        path.alignment = .right
        path.font = .r6Font(ofSize: 11)
        path.textColor = .secondaryLabelColor
        icon.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        icon.contentTintColor = .secondaryLabelColor
        addSubview(icon)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ hit: FindHit, label: String) {
        let symbol: String
        let type: String
        switch hit.item.id.target {
        case .row: (symbol, type) = ("text.alignleft", "본문")
        case .attachment: (symbol, type) = ("paperclip", "첨부")
        case .comment: (symbol, type) = ("bubble.left", "댓글")
        }
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        full = hit.snippet(leading: 6, limit: 150)
        compact = hit.snippet(leading: 0, limit: 150)
        path.stringValue = label
        toolTip = [type, full.string, hit.item.path].joined(separator: " · ")
        setAccessibilityLabel(toolTip)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = max(0, bounds.width - 24)
        let labelWidth = min(ceil(path.intrinsicContentSize.width), floor(width * 0.38))
        let available = max(0, width - labelWidth - 6)
        let snippet = available < 130 ? compact : full
        if !passage.attributedStringValue.isEqual(to: snippet) { passage.attributedStringValue = snippet }
        icon.frame = NSRect(x: 0, y: floor(bounds.midY - 8), width: 16, height: 17)
        passage.frame = NSRect(x: 21, y: floor(bounds.midY - 9), width: available, height: 19)
        path.frame = NSRect(x: bounds.width - 3 - labelWidth, y: floor(bounds.midY - 8), width: labelWidth, height: 16)
    }
}

extension FindHit {
    /// Start near the first hit so a narrow sidebar cannot hide it behind a long prefix.
    @MainActor
    func snippet(leading: Int, limit: Int) -> NSAttributedString {
        assert(leading >= 0 && limit > leading)
        let text = item.text as NSString
        let first = ranges.first?.location ?? 0
        let start = max(0, first - leading)
        let length = min(limit, text.length - start)
        let section = text.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: length))
        let body = text.substring(with: section).components(separatedBy: .newlines).joined(separator: "↵")
        let prefix = section.location > 0 && leading > 0 ? "…" : ""
        let result = NSMutableAttributedString(string: prefix + body, attributes: [.font: NSFont.r6Font()])
        for range in ranges {
            let marked = NSIntersectionRange(range, section)
            guard marked.length > 0 else { continue }
            let local = NSRange(location: marked.location - section.location + prefix.utf16.count, length: marked.length)
            result.addAttributes([.backgroundColor: NSColor.systemYellow.withAlphaComponent(0.65),
                                  .foregroundColor: NSColor.black], range: local)
        }
        return result
    }
}
