import AppKit

/// Let the header, rows and status messages use the same edges, independent of AppKit's table insets.
class FindTable: NSTableView {
    init(columnID: String, height: CGFloat) {
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(columnID))
        column.minWidth = 0
        column.resizingMask = .autoresizingMask
        addTableColumn(column)
        headerView = nil
        style = .fullWidth
        rowHeight = height
        backgroundColor = .clear
        intercellSpacing = .zero
        allowsEmptySelection = true
    }

    required init?(coder: NSCoder) { nil }

    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        guard column == 0, (0..<numberOfRows).contains(row) else { return frame }
        frame.origin.x = FindLayout.inset
        frame.size.width = max(0, bounds.width - 2 * FindLayout.inset)
        return frame
    }
}

/// A selection identifies one occurrence, even when several hits belong to the same row.
final class FindList: FindTable, NSTableViewDataSource, NSTableViewDelegate {
    weak var find: FindPanel?
    private(set) var items: [FindHit] = []
    var selected: FindHit? { items.indices.contains(selectedRow) ? items[selectedRow] : nil }
    private var labels = FindResultLabels()
    private var wheelDistance: CGFloat = 0

    init() {
        super.init(columnID: "passage", height: 27)
        dataSource = self
        delegate = self
        target = self
        action = #selector(clicked)
        setAccessibilityLabel("검색 결과")
    }

    required init?(coder: NSCoder) { nil }

    func show(_ hits: [FindHit], keeping id: FindHit.ID?) {
        items = hits
        labels = FindResultLabels(hits)
        wheelDistance = 0
        reloadData()
        if let id, let row = hits.firstIndex(where: { $0.id == id }) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else {
            deselectAll(nil)
        }
        window?.invalidateCursorRects(for: self)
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
        let hit = items[clickedRow]
        select(clickedRow, preview: false)
        // AppKit finishes assigning table focus after the mouse action.
        Task { @MainActor [weak self] in
            guard let self, hit.isSameOccurrence(as: self.selected) else { return }
            self.activate()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let find, !items.isEmpty, bounds.height > visibleRect.height else {
            super.scrollWheel(with: event)
            return
        }
        let delta = -event.scrollingDeltaY
        if event.phase == .began { wheelDistance = 0 }
        guard delta != 0, event.momentumPhase.isEmpty, !find.search.input.hasMarkedText() else { return }
        if event.hasPreciseScrollingDeltas {
            if wheelDistance.sign != delta.sign { wheelDistance = 0 }
            wheelDistance += delta
            guard abs(wheelDistance) >= rowHeight else { return }
            wheelDistance.formTruncatingRemainder(dividingBy: rowHeight)
        }
        find.step(delta > 0 ? 1 : -1)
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
        cell.show(hit, label: labels.label(for: hit, at: row))
        return cell
    }
}
