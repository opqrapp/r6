import AppKit

private final class SidebarItem: NSObject {
    var entry: WorkspaceEntry
    var expandedChildren: Set<String> = []

    init(_ entry: WorkspaceEntry) {
        self.entry = entry
    }
}

final class WorkspaceSidebar: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var onAction: ((WorkspaceAction, WorkspaceEntry?) -> Void)?
    var onMove: ((WorkspaceEntry, String?) -> Void)?
    var isPinned: ((String) -> Bool)?
    var onTogglePin: ((WorkspaceEntry) -> Void)?
    var onSelect: (() -> Void)?
    var shortcutDocument: WorkspaceEntry? {
        didSet {
            if shortcutDocument != nil { tree.deselectAll(nil) }
        }
    }
    var selection: WorkspaceEntry? { shortcutDocument ?? item(at: tree.selectedRow)?.entry }

    private let name: String
    private var reloading = false
    private let scroll = NSScrollView()
    private let tree = SidebarTree()
    private var currentID: String?
    private var items: [String: SidebarItem] = [:]
    private var children: [String?: [SidebarItem]] = [:]

    init(name: String) {
        self.name = name
        super.init(frame: NSRect(x: 0, y: 0, width: 232, height: 600))
        scroll.frame = bounds
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = tree
        addSubview(scroll)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry"))
        column.resizingMask = .autoresizingMask
        column.minWidth = 0
        tree.addTableColumn(column)
        tree.outlineTableColumn = column
        tree.headerView = nil
        tree.style = .inset
        tree.backgroundColor = .clear
        tree.rowHeight = 26
        tree.indentationPerLevel = 13
        tree.allowsEmptySelection = true
        tree.setAccessibilityLabel("워크스페이스 탐색기")
        tree.sidebar = self
        tree.follow(scroll.contentView)
        tree.dataSource = self
        tree.delegate = self
        tree.target = self
        tree.action = #selector(click)
        tree.doubleAction = #selector(doubleClick)
        tree.registerForDraggedTypes([Self.dragType])
        tree.setDraggingSourceOperationMask(.move, forLocal: true)
        tree.setDraggingSourceOperationMask([], forLocal: false)
    }

    required init?(coder: NSCoder) { nil }

    func reload(_ entries: [WorkspaceEntry], currentID: String?, selectID: String?) {
        let selectedID = selectID ?? item(at: tree.selectedRow)?.entry.id
        let origin = scroll.documentVisibleRect.origin
        reloading = true
        defer {
            if selectID == nil { tree.scroll(origin) }
            reloading = false
        }
        self.currentID = currentID
        // NSOutlineView tracks visible expanded folders by object identity.
        var next: [String: SidebarItem] = [:]
        next.reserveCapacity(entries.count)
        for entry in entries {
            let item = items[entry.id] ?? SidebarItem(entry)
            item.entry = entry
            next[entry.id] = item
        }
        items = next
        if let shortcutDocument {
            self.shortcutDocument = selectID == nil ? items[shortcutDocument.id]?.entry : nil
        }
        let ordered = items.values.sorted { a, b in
            let l = a.entry, r = b.entry
            if (l.kind == .folder) != (r.kind == .folder) { return l.kind == .folder }
            let order = l.name.localizedStandardCompare(r.name)
            return order == .orderedSame ? l.id < r.id : order == .orderedAscending
        }
        children = Dictionary(grouping: ordered) { $0.entry.parent }
        tree.reloadData()
        fitColumn()
        guard let selectedID, let item = items[selectedID] else {
            tree.deselectAll(nil)
            return
        }
        if selectID != nil {
            var path: [SidebarItem] = []
            var parent = item.entry.parent
            while let id = parent, let folder = items[id], path.count < items.count {
                path.append(folder)
                parent = folder.entry.parent
            }
            for folder in path.reversed() { tree.expandItem(folder) }
        }
        let row = tree.row(forItem: item)
        guard row >= 0 else {
            tree.deselectAll(nil)
            return
        }
        tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        if selectID != nil {
            // Keep the name readable to the left of the trailing disclosure button.
            let cell = tree.frameOfCell(atColumn: 0, row: row)
            tree.scrollToVisible(NSRect(x: max(0, cell.minX - 12), y: cell.minY, width: 150, height: cell.height))
        }
    }

    private func item(at row: Int) -> SidebarItem? {
        guard row >= 0, row < tree.numberOfRows else { return nil }
        return tree.item(atRow: row) as? SidebarItem
    }

    private func children(of item: Any?) -> [SidebarItem] {
        children[(item as? SidebarItem)?.entry.id] ?? []
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        children(of: item).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        children(of: item)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? SidebarItem)?.entry.kind == .folder
    }

    // Reloading while a parent is collapsed loses AppKit's record of hidden expansions.
    func outlineViewItemWillCollapse(_ notification: Notification) {
        guard let item = notification.userInfo?["NSObject"] as? SidebarItem else { return }
        item.expandedChildren = Set(children(of: item).filter { tree.isItemExpanded($0) }.map { $0.entry.id })
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard let item = notification.userInfo?["NSObject"] as? SidebarItem else { return }
        for child in children(of: item) where item.expandedChildren.contains(child.entry.id) {
            tree.expandItem(child)
        }
        item.expandedChildren.removeAll()
        fitColumn()
    }

    func outlineViewItemDidCollapse(_ notification: Notification) { fitColumn() }

    private func fitColumn() {
        guard let column = tree.outlineTableColumn else { return }
        let depth = (0..<tree.numberOfRows).reduce(0) { max($0, tree.level(forRow: $1)) }
        let width = 124 + CGFloat(depth) * tree.indentationPerLevel
        let shrinking = width < column.minWidth
        column.minWidth = width
        // Shrink the document view too, or a collapsed folder can leave every name offscreen.
        if shrinking { tree.frame.size.width = scroll.contentSize.width }
        tree.sizeLastColumnToFit()
        tree.tile()
        tree.window?.invalidateCursorRects(for: tree)
    }

    func outlineView(_ outlineView: NSOutlineView, objectValueFor tableColumn: NSTableColumn?, byItem item: Any?) -> Any? {
        (item as? SidebarItem)?.entry.name
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let entry = (item as? SidebarItem)?.entry else { return nil }
        let cell = tree.makeView(withIdentifier: SidebarCell.key, owner: self) as? SidebarCell ?? SidebarCell()
        cell.show(entry, current: currentID == entry.id)
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !reloading, tree.selectedRow >= 0 else { return }
        shortcutDocument = nil
        onSelect?()
    }

    @objc func selectRoot() {
        shortcutDocument = nil
        tree.deselectAll(nil)
        onSelect?()
        window?.makeFirstResponder(tree)
    }

    @objc private func click() {
        guard tree.clickedRow >= 0 else { selectRoot(); return }
        activate(row: tree.clickedRow, openFile: false)
    }

    @objc private func doubleClick() {
        if item(at: tree.clickedRow)?.entry.kind == .file { activate(row: tree.clickedRow, openFile: true) }
    }

    func activate(row: Int, openFile: Bool) {
        guard let item = item(at: row) else { return }
        switch item.entry.kind {
        case .folder:
            if tree.isItemExpanded(item) { tree.collapseItem(item) }
            else { tree.expandItem(item) }
        case .document:
            onAction?(.open, item.entry)
        case .file:
            if openFile { onAction?(.open, item.entry) }
        }
    }

    func addMenu() -> NSMenu {
        let entry = selection
        let folder = entry?.kind == .folder ? entry : entry?.parent.flatMap { items[$0]?.entry }
        return menu(for: entry, addLocation: folder?.name ?? "\(name) (최상위)")
    }

    @objc func showAddMenu(_ sender: NSButton) {
        addMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    func contextMenu(row: Int) -> NSMenu {
        menu(for: item(at: row)?.entry, canAttach: currentID != nil)
    }
}

extension WorkspaceSidebar {
    static let dragType = NSPasteboard.PasteboardType("app.r6.workspace-entry")

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let entry = (item as? SidebarItem)?.entry, onMove != nil else { return nil }
        let writer = NSPasteboardItem()
        return writer.setString(entry.id, forType: Self.dragType) ? writer : nil
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem: Any?, proposedChildIndex: Int) -> NSDragOperation {
        // Names determine order. Even at row edges, highlight the folder instead of an insertion line.
        let point = tree.convert(info.draggingLocation, from: nil)
        guard tree.visibleRect.contains(point) else { return [] }
        let folder = item(at: tree.row(at: point))
        guard source(info, movingTo: folder) != nil else { return [] }
        tree.setDropItem(folder, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return .move
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool {
        guard index == NSOutlineViewDropOnItemIndex, item == nil || item is SidebarItem else { return false }
        return move(info, to: item as? SidebarItem)
    }

    func acceptsRootDrop(_ info: NSDraggingInfo) -> Bool {
        source(info, movingTo: nil) != nil
    }

    func dropAtRoot(_ info: NSDraggingInfo) -> Bool {
        move(info, to: nil)
    }

    private func move(_ info: NSDraggingInfo, to folder: SidebarItem?) -> Bool {
        guard let onMove, let entry = source(info, movingTo: folder) else { return false }
        onMove(entry, folder?.entry.id)
        return true
    }

    private func source(_ info: NSDraggingInfo, movingTo folder: SidebarItem?) -> WorkspaceEntry? {
        guard onMove != nil, (info.draggingSource as? NSOutlineView) === tree,
              info.draggingSourceOperationMask.contains(.move),
              let id = info.draggingPasteboard.string(forType: Self.dragType),
              let entry = items[id]?.entry, entry.parent != folder?.entry.id else { return nil }
        if let folder, items[folder.entry.id] !== folder { return nil }
        if children(of: folder).contains(where: { $0.entry.name == entry.name }) { return nil }
        var ancestor = folder?.entry.id
        for _ in items.indices {
            guard let parent = ancestor else { return entry }
            guard parent != id, let container = items[parent]?.entry, container.kind == .folder else { return nil }
            ancestor = container.parent
        }
        return nil
    }
}
