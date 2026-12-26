import AppKit

final class WorkspaceSidebar: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var onExpand: ((WorkspaceChoice) -> Void)?
    var onCollapse: ((WorkspaceChoice) -> Void)?
    var onOpenSpace: ((WorkspaceChoice, WorkspaceEntry?) -> Void)?
    var onWorkspaceMenu: ((WorkspaceChoice) -> NSMenu)?
    var onAction: ((WorkspaceAction, WorkspaceEntry?) -> Void)?
    var onMove: ((WorkspaceEntry, String?) -> Void)?
    var canOrganize = true
    var isPinned: ((String) -> Bool)?
    var onTogglePin: ((WorkspaceEntry) -> Void)?
    var onSelect: (() -> Void)?
    var shortcutDocument: WorkspaceEntry? {
        didSet {
            if shortcutDocument != nil { tree.deselectAll(nil) }
        }
    }
    var selection: WorkspaceEntry? {
        if let shortcutDocument { return shortcutDocument }
        guard let item = item(at: tree.selectedRow), item.space === active else { return nil }
        return item.entry
    }

    var name: String
    private var reloading = false
    private let scroll = NSScrollView()
    let tree = SidebarTree()
    private var currentID: String?
    var canAttach: Bool { currentID != nil }
    private(set) var activeSpaceID: String?
    private(set) var active = SidebarSpace()
    private var spaces: [String: SidebarSpace] = [:]
    private var roots: [SidebarSpace] = []
    private var offline = false
    private let empty = SidebarNotice()
    var activeSpaceVisible: Bool {
        guard let activeSpaceID else { return true }
        return spaces[activeSpaceID] === active
    }

    init(name: String) {
        self.name = name
        super.init(frame: NSRect(x: 0, y: 0, width: 232, height: 600))
        tree.install(in: self, scroll: scroll)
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
        self.currentID = currentID
        active.update(entries)
        if let shortcutDocument {
            self.shortcutDocument = selectID == nil ? active.items[shortcutDocument.id]?.entry : nil
        }
        reloadTree(selectID: selectID)
    }

    private func reloadTree(selectID: String?, expandRoot: Bool = false) {
        let selected: Any?
        if let selectID, activeSpaceVisible { selected = active.items[selectID] }
        else { selected = node(at: tree.selectedRow) }
        let origin = scroll.documentVisibleRect.origin
        reloading = true
        defer {
            if selectID == nil { tree.scroll(origin) }
            reloading = false
        }
        tree.reloadData()
        if activeSpaceVisible && activeSpaceID != nil && (expandRoot || selectID != nil) { tree.expandItem(active) }
        tree.fitColumn()
        guard let selected else { tree.deselectAll(nil); return }
        if selectID != nil, let item = selected as? SidebarItem, item.space === active {
            var path: [SidebarItem] = []
            var parent = item.entry.parent
            while let id = parent, let folder = active.items[id], path.count < active.items.count {
                path.append(folder)
                parent = folder.entry.parent
            }
            for folder in path.reversed() { tree.expandItem(folder) }
        }
        let row = tree.row(forItem: selected)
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

    private func item(at row: Int) -> SidebarItem? { node(at: row) as? SidebarItem }

    func node(at row: Int) -> Any? {
        guard row >= 0, row < tree.numberOfRows else { return nil }
        return tree.item(atRow: row)
    }

    private func children(of item: Any?) -> [NSObject] {
        if let group = item as? SidebarSpace {
            if let entries = group.children[nil] { return entries }
            return [group.notice]
        }
        if let item = item as? SidebarItem { return item.space?.children[item.entry.id] ?? [] }
        if activeSpaceID == nil { return active.children[nil] ?? [] }
        if roots.isEmpty { return [empty] }
        return roots
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        children(of: item).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        children(of: item)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        item is SidebarSpace || (item as? SidebarItem)?.entry.kind == .folder
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        !(item is SidebarNotice)
    }

    func outlineViewItemWillCollapse(_ notification: Notification) {
        guard let node = notification.userInfo?["NSObject"] else { return }
        let expanded = Set(children(of: node).compactMap { child in
            tree.isItemExpanded(child) ? (child as? SidebarItem)?.entry.id : nil
        })
        (node as? SidebarItem)?.expandedChildren = expanded
        (node as? SidebarSpace)?.expandedChildren = expanded
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard let node = notification.userInfo?["NSObject"] else { return }
        restoreExpansion(node)
        tree.fitColumn()
        if !reloading, let group = node as? SidebarSpace, group !== active, let choice = group.choice {
            onExpand?(choice)
        }
    }

    private func restoreExpansion(_ node: Any) {
        if let space = node as? SidebarSpace, space.items.isEmpty { return }
        let expanded = (node as? SidebarItem)?.expandedChildren ?? (node as? SidebarSpace)?.expandedChildren ?? []
        for case let child as SidebarItem in children(of: node) where expanded.contains(child.entry.id) {
            tree.expandItem(child)
        }
        (node as? SidebarItem)?.expandedChildren.removeAll()
        (node as? SidebarSpace)?.expandedChildren.removeAll()
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        tree.fitColumn()
        if !reloading, let group = notification.userInfo?["NSObject"] as? SidebarSpace,
           group !== active, let choice = group.choice {
            onCollapse?(choice)
            group.update([], message: "불러오는 중…")
        }
    }

    func outlineView(_ outlineView: NSOutlineView, objectValueFor tableColumn: NSTableColumn?, byItem item: Any?) -> Any? {
        if let space = item as? SidebarSpace { return space.choice?.name ?? name }
        if let notice = item as? SidebarNotice { return notice.text }
        return (item as? SidebarItem)?.entry.name
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let cell = tree.makeView(withIdentifier: SidebarCell.key, owner: self) as? SidebarCell ?? SidebarCell()
        if let space = item as? SidebarSpace {
            cell.showSpace(space, name: space.choice?.name ?? name, current: space === active, offline: offline)
            cell.onMenu = { [weak self, weak space] sender in
                guard let self, let space else { return }
                spaceMenu(space).popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
            }
        } else if let notice = item as? SidebarNotice {
            cell.showNotice(notice)
        } else if let item = item as? SidebarItem {
            cell.show(item.entry, current: item.space === active && currentID == item.entry.id)
        }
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
        if let root = node(at: row) as? SidebarSpace {
            if tree.isItemExpanded(root) { tree.collapseItem(root) }
            else { tree.expandItem(root) }
            return
        }
        guard let item = item(at: row) else { return }
        if item.space !== active, item.entry.kind != .folder {
            if let choice = item.space?.choice, item.entry.kind == .document || openFile {
                onOpenSpace?(choice, item.entry)
            }
            return
        }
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
}

extension WorkspaceSidebar {
    var selectedSpace: WorkspaceChoice? {
        let space = (node(at: tree.selectedRow) as? SidebarSpace) ?? item(at: tree.selectedRow)?.space
        return space === active ? nil : space?.choice
    }

    func configure(choices: [WorkspaceChoice], currentID: String, offline: Bool) {
        let previous = active
        var existing = spaces
        let wasVisible = activeSpaceVisible
        existing[activeSpaceID ?? currentID] = active
        roots = []
        spaces = [:]
        for choice in choices where spaces[choice.id] == nil {
            let group = existing[choice.id] ?? SidebarSpace()
            group.choice = choice
            if choice.id != currentID, existing[choice.id] == nil {
                group.update([], message: "불러오는 중…")
            }
            spaces[choice.id] = group
            roots.append(group)
        }
        empty.text = offline ? "저장된 워크스페이스가 없습니다." : "워크스페이스가 없습니다."
        for (id, group) in existing where spaces[id] == nil {
            if let choice = group.choice { onCollapse?(choice) }
        }
        let changed = activeSpaceID != currentID || !wasVisible
        activeSpaceID = currentID
        active = spaces[currentID] ?? existing[currentID] ?? SidebarSpace()
        if previous !== active {
            shortcutDocument = nil
            self.currentID = nil
            if let choice = active.choice { onCollapse?(choice) }
        }
        self.offline = offline
        let reveal = !wasVisible && activeSpaceVisible ? self.currentID : nil
        reloadTree(selectID: reveal, expandRoot: changed)
    }

    func setPreview(_ entries: [WorkspaceEntry], for id: String, error: String? = nil) {
        guard let group = spaces[id], group !== active, tree.isItemExpanded(group) else { return }
        group.update(entries, message: error ?? "빈 워크스페이스", failed: error != nil)
        let origin = scroll.documentVisibleRect.origin
        tree.reloadItem(group, reloadChildren: true)
        restoreExpansion(group)
        tree.fitColumn()
        tree.scroll(origin)
    }

    func isExpanded(_ choice: WorkspaceChoice) -> Bool {
        guard let group = spaces[choice.id] else { return false }
        return tree.isItemExpanded(group)
    }
}
