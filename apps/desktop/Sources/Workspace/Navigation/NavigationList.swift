import AppKit

/// Pins and search results share the same list.
final class NavigationList: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    enum Mode { case pins, search }
    private static let dragType = NSPasteboard.PasteboardType("com.opqrapp.r6.pin")
    private var query: String?
    var mode: Mode { query == nil ? .pins : .search }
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
        style = .inset
        backgroundColor = .clear
        intercellSpacing = NSSize(width: 0, height: 0)
        allowsEmptySelection = true
        dataSource = self
        delegate = self
        target = self
        action = #selector(clicked)
        registerForDraggedTypes([Self.dragType])
        setDraggingSourceOperationMask(.move, forLocal: true)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ items: [SidebarDestination], query: String?, current: SidebarTarget?, narrow: Bool) {
        guard self.query != query || self.items != items || self.current != current || self.narrow != narrow else { return }
        let returningToPins = self.query != nil && query == nil
        // A collaborator can change the order of search results just before Return.
        let newQuery = self.query != query
        let keep = newQuery ? nil : item(at: selectedRow)?.target
        let selection = keep.flatMap { target in items.firstIndex { $0.target == target } }
        self.query = query
        self.items = items
        self.current = current
        self.narrow = narrow
        setAccessibilityLabel(mode == .search ? "빠른 이동 결과" : "바로가기")
        reloadData()
        if mode == .search && !items.isEmpty && (newQuery || selection != nil) {
            select(selection ?? 0)
        } else if let index = selection {
            selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            deselectAll(nil)
        }
        if returningToPins { scroll(.zero) }
        window?.invalidateCursorRects(for: self)
    }

    func select(_ row: Int) {
        guard items.indices.contains(row) else { return }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        scrollRowToVisible(row)
    }

    func step(_ delta: Int) {
        guard !items.isEmpty else { return }
        select(min(items.count - 1, max(0, selectedRow + delta)))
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

    @objc private func clicked() {
        guard let item = item(at: clickedRow), item.documentID != nil else { return }
        // AppKit finishes assigning table focus after the mouse action. Open with the original result.
        Task { @MainActor [weak self] in
            self?.panel?.activate(item)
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

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if mode == .search { return items[row].path.isEmpty ? 30 : 41 }
        if narrow && !items[row].path.isEmpty { return 41 }
        return 27
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let item = item(at: row) else { return nil }
        let cell = makeView(withIdentifier: NavigationCell.key, owner: self) as? NavigationCell ?? NavigationCell()
        cell.show(item, mode: mode, current: item.target == current)
        return cell
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = event.type == .keyDown ? selectedRow : row(at: convert(event.locationInWindow, from: nil))
        guard let item = item(at: row), let controller = panel?.controller else { return nil }
        let menu = NSMenu()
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
        if mode == .pins {
            add("위로 이동", #selector(movePin(_:)), enabled: row > 0)
            menu.items.last?.tag = -1
            add("아래로 이동", #selector(movePin(_:)), enabled: row + 1 < items.count)
            menu.items.last?.tag = 1
            menu.addItem(.separator())
        }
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
        guard mode == .pins, items.indices.contains(row) else { return nil }
        let writer = NSPasteboardItem()
        writer.setString(String(row), forType: Self.dragType)
        return writer
    }

    private func pinMove(_ info: NSDraggingInfo, before row: Int) -> (SidebarTarget, Int)? {
        guard mode == .pins, info.draggingSource as? NavigationList === self, (0...items.count).contains(row),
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
