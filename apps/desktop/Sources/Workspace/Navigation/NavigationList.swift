import AppKit

/// Only sidebar shortcuts can be reordered by dragging.
final class NavigationList: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    private static let dragType = NSPasteboard.PasteboardType("com.opqrapp.r6.pin")
    private(set) var items: [SidebarDestination] = []
    private var current: SidebarTarget?
    private var narrow = false
    weak var panel: NavigationSidebar?

    init() {
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("location"))
        column.resizingMask = .autoresizingMask
        column.minWidth = 0
        addTableColumn(column)
        headerView = nil
        style = .fullWidth
        backgroundColor = .clear
        intercellSpacing = NSSize(width: 0, height: 0)
        allowsEmptySelection = true
        setAccessibilityLabel("바로가기")
        dataSource = self
        delegate = self
        target = self
        action = #selector(clicked)
        doubleAction = #selector(doubleClicked)
        registerForDraggedTypes([Self.dragType])
        setDraggingSourceOperationMask(.move, forLocal: true)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ items: [SidebarDestination], current: SidebarTarget?, narrow: Bool) {
        guard self.items != items || self.current != current || self.narrow != narrow else { return }
        let keep = item(at: selectedRow)?.target
        self.items = items
        self.current = current
        self.narrow = narrow
        reloadData()
        if let index = items.firstIndex(where: { $0.target == keep }) {
            selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            deselectAll(nil)
        }
        window?.invalidateCursorRects(for: self)
    }

    func select(_ row: Int) {
        guard items.indices.contains(row) else { return }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        scrollRowToVisible(row)
    }

    private func item(at row: Int) -> SidebarDestination? {
        items.indices.contains(row) ? items[row] : nil
    }

    func activate(_ row: Int) {
        guard let item = item(at: row), item.documentID != nil else {
            NSSound.beep()
            return
        }
        panel?.activate(item)
    }

    @objc private func clicked() { openClicked(keepOpen: false) }
    @objc private func doubleClicked() { openClicked(keepOpen: true) }

    private func openClicked(keepOpen: Bool) {
        guard let item = item(at: clickedRow), item.documentID != nil else { return }
        // AppKit finishes assigning table focus after the mouse action. Open with the original result.
        Task { @MainActor [weak self] in
            self?.panel?.activate(item, keepOpen: keepOpen)
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: activate(selectedRow)
        case 53: panel?.cancel()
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

    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        guard column == 0, items.indices.contains(row) else { return frame }
        frame.origin.x = SidebarLayout.leading + SidebarLayout.indent
        frame.size.width = max(0, bounds.width - SidebarLayout.leading - frame.minX)
        return frame
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        SidebarRowView()
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if narrow && !items[row].path.isEmpty { return 41 }
        return SidebarLayout.rowHeight
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let item = item(at: row) else { return nil }
        let cell = makeView(withIdentifier: NavigationCell.key, owner: self) as? NavigationCell ?? NavigationCell()
        cell.show(item, current: item.target == current)
        return cell
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = event.type == .keyDown ? selectedRow : row(at: convert(event.locationInWindow, from: nil))
        guard let item = item(at: row), let controller = panel?.controller else { return nil }
        let menu = NSMenu.r6Menu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.representedObject = item
            entry.isEnabled = enabled
        }
        if item.documentID != nil {
            add("열기", #selector(openItem(_:)))
            add("탐색기에서 보기", #selector(reveal(_:)))
            menu.addItem(.separator())
        }
        add("위로 이동", #selector(movePin(_:)), enabled: row > 0)
        menu.items.last?.tag = -1
        add("아래로 이동", #selector(movePin(_:)), enabled: row + 1 < items.count)
        menu.items.last?.tag = 1
        menu.addItem(.separator())
        let pinned = controller.navigation.pins.contains(item.target)
        add(pinned ? "바로가기에서 해제" : "바로가기에 추가", #selector(togglePin(_:)))
        return menu
    }

    @objc private func openItem(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? SidebarDestination else { return }
        panel?.activate(item)
    }

    @objc private func reveal(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? SidebarDestination, let id = item.documentID else { return }
        panel?.controller?.revealDocument(id)
    }

    @objc private func togglePin(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? SidebarDestination else { return }
        panel?.controller?.togglePin(item.target)
    }

    @objc private func movePin(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? SidebarDestination,
              let index = items.firstIndex(where: { $0.target == item.target }) else { return }
        panel?.movePin(item.target, to: index + sender.tag)
    }

    // Only the pin list accepts insertion lines. The file tree has its own pasteboard type.
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard items.indices.contains(row) else { return nil }
        let writer = NSPasteboardItem()
        writer.setString(String(row), forType: Self.dragType)
        return writer
    }

    private func pinMove(_ info: NSDraggingInfo, before row: Int) -> (SidebarTarget, Int)? {
        guard info.draggingSource as? NavigationList === self, (0...items.count).contains(row),
              let value = info.draggingPasteboard.string(forType: Self.dragType), let from = Int(value),
              let item = item(at: from) else { return nil }
        let to = from < row ? row - 1 : row
        return from == to ? nil : (item.target, to)
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo,
                   proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        var before = row
        if operation == .on && items.indices.contains(row) {
            let y = convert(info.draggingLocation, from: nil).y
            if y > rect(ofRow: row).midY { before += 1 }
        }
        guard pinMove(info, before: before) != nil else { return [] }
        setDropRow(before, dropOperation: .above)
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo,
                   row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard let (target, index) = pinMove(info, before: row) else { return false }
        panel?.movePin(target, to: index)
        return true
    }
}
