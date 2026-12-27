import AppKit

final class WorkspaceSidebar: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var onExpand: ((WorkspaceChoice) -> Void)?
    var onCollapse: ((WorkspaceChoice) -> Void)?
    var onSpaceAction: ((WorkspaceChoice, WorkspaceAction, WorkspaceEntry?, Bool) -> Void)?
    var onOrganizationMenu: ((String) -> NSMenu)?
    var onWorkspaceMenu: ((WorkspaceChoice) -> NSMenu)?
    var onAction: ((WorkspaceAction, WorkspaceEntry?) -> Void)?
    var onMove: ((WorkspaceEntry, String?) -> Void)?
    var canOrganize = true
    var isPinned: ((String) -> Bool)?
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
    private var restoringSelection = false
    private let scroll = NSScrollView()
    let tree = SidebarTree()
    private var currentID: String?
    var canAttach: Bool { currentID != nil }
    private(set) var activeSpaceID: String?
    private(set) var active = SidebarSpace()
    private var spaces: [String: SidebarSpace] = [:]
    private var roots: [SidebarOrganization] = []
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

    // Panel focus must never rebuild or expand the tree.
    func activateDocument(_ id: String) {
        guard currentID != id else { return }
        let previous = currentID
        currentID = id
        if let previous { updateVisibleDocument(previous, current: false) }
        updateVisibleDocument(id, current: true)
        shortcutDocument = nil
        restoringSelection = true
        defer { restoringSelection = false }
        if let item = active.items[id], tree.row(forItem: item) >= 0 {
            tree.selectRowIndexes(IndexSet(integer: tree.row(forItem: item)), byExtendingSelection: false)
        } else {
            tree.deselectAll(nil)
            shortcutDocument = active.items[id]?.entry
        }
    }

    private func updateVisibleDocument(_ id: String, current: Bool) {
        guard let item = active.items[id] else { return }
        let index = tree.row(forItem: item)
        guard index >= 0, let row = tree.rowView(atRow: index, makeIfNecessary: false) as? SidebarRowView else { return }
        row.current = current
        row.sidebarCell?.show(item.entry, current: current)
    }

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
        restoringSelection = true
        defer {
            if selectID == nil { tree.scroll(origin) }
            restoringSelection = false
        }
        tree.changeBranches {
            tree.reloadContents()
            if activeSpaceVisible, expandRoot || selectID != nil,
               let organization = roots.first(where: { $0.id == active.choice?.organizationID }) {
                tree.expandItem(organization)
                tree.expandItem(active)
            }
            if selectID != nil, let item = selected as? SidebarItem, item.space === active {
                var path: [SidebarItem] = []
                var parent = item.entry.parent
                while let id = parent, let folder = active.items[id], path.count < active.items.count {
                    path.append(folder)
                    parent = folder.entry.parent
                }
                for folder in path.reversed() { tree.expandItem(folder) }
            }
        }
        guard let selected else { tree.deselectAll(nil); return }
        let row = tree.row(forItem: selected)
        guard row >= 0 else {
            tree.deselectAll(nil)
            return
        }
        tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        if selectID != nil { tree.revealName(at: row) }
    }

    private func item(at row: Int) -> SidebarItem? { node(at: row) as? SidebarItem }

    func node(at row: Int) -> Any? {
        guard row >= 0, row < tree.numberOfRows else { return nil }
        return tree.item(atRow: row)
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if let organization = item as? SidebarOrganization { return max(1, organization.spaces.count) }
        if let group = item as? SidebarSpace { return group.children[nil]?.count ?? 1 }
        if let item = item as? SidebarItem { return item.space?.children[item.entry.id]?.count ?? 0 }
        if activeSpaceID == nil { return active.children[nil]?.count ?? 0 }
        return max(1, roots.count)
    }

    // AppKit requests each child separately. Upcasting the whole array per row is quadratic.
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let organization = item as? SidebarOrganization {
            if organization.spaces.isEmpty { return organization.notice }
            return organization.spaces[index]
        }
        if let group = item as? SidebarSpace {
            guard let entries = group.children[nil] else { return group.notice }
            return entries[index]
        }
        if let item = item as? SidebarItem {
            guard let children = item.space?.children[item.entry.id] else { preconditionFailure() }
            return children[index]
        }
        if activeSpaceID == nil { return active.children[nil]![index] }
        if roots.isEmpty { return empty }
        return roots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        item is SidebarOrganization || item is SidebarSpace || (item as? SidebarItem)?.entry.kind == .folder
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        !(item is SidebarNotice)
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let row = tree.makeView(withIdentifier: SidebarRowView.key, owner: self) as? SidebarRowView ?? SidebarRowView()
        row.identifier = SidebarRowView.key
        row.tree = tree
        let node = item as? SidebarItem
        row.current = node?.space === active && node?.entry.id == currentID
        return row
    }

    func outlineView(_ outlineView: NSOutlineView, didAdd rowView: NSTableRowView, forRow row: Int) {
        (rowView as? SidebarRowView)?.updateHighlight()
    }

    func outlineViewItemWillCollapse(_ notification: Notification) {
        guard !tree.reloadingItems, let node = notification.userInfo?["NSObject"] as? NSObject else { return }
        tree.rememberExpansion(of: node)
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard !tree.reloadingItems, let node = notification.userInfo?["NSObject"] as? NSObject else { return }
        tree.restoreExpansion(of: node)
        if let group = node as? SidebarSpace, group !== active, let choice = group.choice {
            onExpand?(choice)
        }
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        guard !tree.reloadingItems else { return }
        if let group = notification.userInfo?["NSObject"] as? SidebarSpace,
           group !== active, let choice = group.choice {
            onCollapse?(choice)
            group.update([], message: "불러오는 중…")
        }
    }

    func outlineView(_ outlineView: NSOutlineView, objectValueFor tableColumn: NSTableColumn?, byItem item: Any?) -> Any? {
        if let organization = item as? SidebarOrganization { return organization.title }
        if let space = item as? SidebarSpace { return space.choice?.name ?? name }
        if let notice = item as? SidebarNotice { return notice.text }
        return (item as? SidebarItem)?.entry.name
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let cell = tree.makeView(withIdentifier: SidebarCell.key, owner: self) as? SidebarCell ?? SidebarCell()
        if let organization = item as? SidebarOrganization {
            cell.showOrganization(organization)
        } else if let space = item as? SidebarSpace {
            cell.showSpace(space, name: space.choice?.name ?? name, current: space === active, offline: offline)
        } else if let notice = item as? SidebarNotice {
            cell.showNotice(notice)
        } else if let item = item as? SidebarItem {
            cell.show(item.entry, current: item.space === active && currentID == item.entry.id)
        }
        if hasMenu(item) {
            cell.setMenu { [weak self] sender in
                guard let self else { return }
                let row = tree.row(for: sender)
                guard row >= 0 else { return }
                contextMenu(row: row).popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
            }
        } else {
            cell.setMenu(nil)
        }
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !restoringSelection, !tree.reloadingItems, tree.selectedRow >= 0 else { return }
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

    func openKeepingFocus() {
        guard let node = item(at: tree.selectedRow), node.entry.kind == .document else { return }
        activate(row: tree.selectedRow, openFile: false, keepFocus: true)
    }

    func activate(row: Int, openFile: Bool, keepFocus: Bool = false) {
        if let root = node(at: row), root is SidebarOrganization || root is SidebarSpace {
            if tree.isItemExpanded(root) { tree.collapseItem(root) }
            else { tree.expandItem(root) }
            return
        }
        guard let item = item(at: row) else { return }
        if item.space !== active, item.entry.kind != .folder {
            if let choice = item.space?.choice, item.entry.kind == .document || openFile {
                onSpaceAction?(choice, .open, item.entry, keepFocus)
            }
            return
        }
        switch item.entry.kind {
        case .folder:
            if tree.isItemExpanded(item) { tree.collapseItem(item) }
            else { tree.expandItem(item) }
        case .document:
            onAction?(.open, item.entry)
            if keepFocus { window?.makeFirstResponder(tree) }
        case .file:
            if openFile { onAction?(.open, item.entry) }
        }
    }
}

extension WorkspaceSidebar {
    var selectedOrganizationID: String? {
        (node(at: tree.selectedRow) as? SidebarOrganization)?.id
    }

    func revealOrganization(_ id: String) {
        guard let root = roots.first(where: { $0.id == id }) else { return }
        tree.expandItem(root)
        let row = tree.row(forItem: root)
        guard row >= 0 else { return }
        tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        let frame = tree.rect(ofRow: row)
        tree.scrollToVisible(NSRect(x: 0, y: frame.minY, width: tree.visibleRect.width, height: frame.height))
    }

    var selectedSpace: WorkspaceChoice? {
        let space = (node(at: tree.selectedRow) as? SidebarSpace) ?? item(at: tree.selectedRow)?.space
        return space === active ? nil : space?.choice
    }

    func configure(profile: AccountProfile, choices: [WorkspaceChoice], currentID: String, offline: Bool) {
        let previous = active
        var existing = spaces
        let wasVisible = activeSpaceVisible
        existing[activeSpaceID ?? currentID] = active
        let existingRoots = Dictionary(uniqueKeysWithValues: roots.map { ($0.id, $0) })
        let grouped = Dictionary(grouping: choices, by: \.organizationID)
        spaces = [:]
        roots = profile.organizations.map { organization in
            let root = existingRoots[organization.id] ?? SidebarOrganization(id: organization.id)
            root.title = profile.organizationTitle(organization)
            root.personal = profile.personalOrganizationID == root.id
            root.canManage = organization.role == "admin"
            root.notice.text = offline ? "저장된 워크스페이스가 없습니다." : "워크스페이스가 없습니다."
            root.spaces = []
            for choice in grouped[root.id] ?? [] where spaces[choice.id] == nil {
                let group = existing[choice.id] ?? SidebarSpace()
                group.choice = choice
                if choice.id != currentID, existing[choice.id] == nil {
                    group.update([], message: "불러오는 중…")
                }
                spaces[choice.id] = group
                root.spaces.append(group)
            }
            return root
        }
        empty.text = "조직이 없습니다."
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
        tree.changeBranches {
            tree.reloadContents(of: group)
            tree.restoreExpansion(of: group)
        }
        tree.scroll(origin)
    }

    func isExpanded(_ choice: WorkspaceChoice) -> Bool {
        guard let group = spaces[choice.id] else { return false }
        return tree.isItemExpanded(group)
    }
}
