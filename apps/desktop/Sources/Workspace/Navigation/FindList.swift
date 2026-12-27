import AppKit

/// A selection identifies one occurrence, even when several hits belong to the same row.
final class FindList: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    weak var find: FindPanel?
    private(set) var items: [FindHit] = []
    var selected: FindHit? { items.indices.contains(selectedRow) ? items[selectedRow] : nil }

    init() {
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("passage"))
        column.minWidth = 0
        column.resizingMask = .autoresizingMask
        addTableColumn(column)
        headerView = nil
        style = .inset
        rowHeight = 45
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
        reloadData()
        let row = id.flatMap { key in hits.firstIndex { $0.id == key } } ?? (id == nil ? 0 : -1)
        if items.indices.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else {
            deselectAll(nil)
        }
        window?.invalidateCursorRects(for: self)
    }

    func select(_ row: Int) {
        guard items.indices.contains(row) else { return }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        scrollRowToVisible(row)
        find?.followSelection()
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
        cell.show(items[row])
        return cell
    }
}

private final class FindCell: NSTableCellView {
    static let key = NSUserInterfaceItemIdentifier("FindCell")
    private let icon = NSImageView()
    private let passage = NSTextField(labelWithString: "")
    private let path = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = Self.key
        for label in [passage, path] {
            label.maximumNumberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        path.lineBreakMode = .byTruncatingMiddle
        path.font = .r6Font(ofSize: 11)
        path.textColor = .secondaryLabelColor
        icon.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        icon.contentTintColor = .secondaryLabelColor
        addSubview(icon)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ hit: FindHit) {
        let symbol: String
        let type: String
        switch hit.item.id.target {
        case .row: (symbol, type) = ("text.alignleft", "본문")
        case .attachment: (symbol, type) = ("paperclip", "첨부")
        case .comment: (symbol, type) = ("bubble.left", "댓글")
        }
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        passage.attributedStringValue = Self.snippet(hit)
        path.stringValue = hit.item.path
        toolTip = [type, passage.stringValue, path.stringValue].joined(separator: " · ")
        setAccessibilityLabel(toolTip)
    }

    override func layout() {
        super.layout()
        let width = max(0, bounds.width - 24)
        icon.frame = NSRect(x: 0, y: 23, width: 16, height: 17)
        passage.frame = NSRect(x: 21, y: 21, width: width, height: 19)
        path.frame = NSRect(x: 21, y: 5, width: width, height: 16)
    }

    /// Start near the first hit so a narrow sidebar cannot hide it behind a long prefix.
    private static func snippet(_ hit: FindHit) -> NSAttributedString {
        let text = hit.item.text as NSString
        let first = hit.ranges.first?.location ?? 0
        let start = first > 8 ? first - 6 : 0
        let section = text.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: min(150, text.length - start)))
        let body = text.substring(with: section).components(separatedBy: .newlines).joined(separator: "↵")
        let prefix = section.location > 0 ? "…" : ""
        let result = NSMutableAttributedString(string: prefix + body, attributes: [.font: NSFont.r6Font()])
        for range in hit.ranges {
            let marked = NSIntersectionRange(range, section)
            guard marked.length > 0 else { continue }
            let local = NSRange(location: marked.location - section.location + prefix.utf16.count, length: marked.length)
            result.addAttributes([.backgroundColor: NSColor.systemYellow.withAlphaComponent(0.65),
                                  .foregroundColor: NSColor.black], range: local)
        }
        return result
    }
}
