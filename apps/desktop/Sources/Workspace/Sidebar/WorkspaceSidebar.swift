import AppKit

final class WorkspaceSidebar: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var onExpand: ((WorkspaceChoice) -> Void)?
    var onCollapse: ((WorkspaceChoice) -> Void)?
    var onSpaceAction: ((WorkspaceChoice, WorkspaceAction, WorkspaceEntry?, Bool) -> Void)?
    var onOrganizationMenu: ((String) -> NSMenu)?
    var onWorkspaceMenu: ((WorkspaceChoice) -> NSMenu)?
    var onAction: ((WorkspaceAction, WorkspaceEntry?) -> Void)?
    var onMove: ((WorkspaceEntry, String?) -> Void)?
    var onFileCommand: ((SidebarFileRequest, Bool) -> Bool)?
    var onTransfer: ((SidebarTransfer, @escaping (Bool) -> Void) -> Void)?
    var pendingClipboard: WorkspaceFileClipboard?
    private weak var cutSpace: SidebarSpace?
    private var cutIDs: Set<String> = []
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
    private let scroll = AppScrollView()
    let fileStatus = SidebarFileStatus()
    private var lastWidth: CGFloat = 0
    let tree = SidebarTree()
    private var currentID: String?
    var canAttach: Bool { currentID != nil }
    private(set) var activeSpaceID: String?
    private(set) var active = SidebarSpace()
    private(set) var spaces: [String: SidebarSpace] = [:]
    private(set) var roots: [SidebarOrganization] = []
    var nameEdit: SidebarNameEdit?
    private var offline = false
    let empty = SidebarNotice()
    var activeSpaceVisible: Bool {
        guard let activeSpaceID else { return true }
        return spaces[activeSpaceID] === active
    }

    init(name: String) {
        self.name = name
        super.init(frame: NSRect(x: 0, y: 0, width: 232, height: 600))
        tree.install(in: self, scroll: scroll)
        addSubview(fileStatus)
        tree.sidebar = self
        tree.dataSource = self
        tree.delegate = self
        tree.registerForDraggedTypes([Self.dragType])
        tree.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        tree.setDraggingSourceOperationMask([], forLocal: false)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let height: CGFloat = fileStatus.isHidden ? 0 : 24
        let (footer, body) = bounds.divided(atDistance: height, from: .minYEdge)
        if !fileStatus.isHidden { fileStatus.frame = footer.insetBy(dx: min(8, footer.width / 2), dy: 0) }
        if scroll.frame != body { scroll.frame = body }
        // NSTableView can call setFrameSize while computing row heights, so resize from the parent.
        guard lastWidth != bounds.width else { return }
        lastWidth = bounds.width
        updateEditorHeight()
    }

    // Panel focus must never rebuild or expand the tree.
    func activateDocument(_ id: String) {
        guard currentID != id else { return }
        let previous = currentID
        currentID = id
        updateVisibleItem(previous)
        updateVisibleItem(id)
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

    func showCutFiles(_ ids: Set<String>, in space: SidebarSpace) {
        let previous = cutSpace
        let old = cutIDs
        cutSpace = space
        cutIDs = ids
        if let previous {
            for id in old { updateVisibleItem(id, in: previous) }
        }
        for id in ids { updateVisibleItem(id, in: space) }
    }

    private func updateVisibleItem(_ id: String?, in space: SidebarSpace? = nil) {
        guard let id, let item = (space ?? active).items[id] else { return }
        let index = tree.row(forItem: item)
        guard index >= 0, let row = tree.rowView(atRow: index, makeIfNecessary: false) as? SidebarRowView else { return }
        row.current = item.space === active && currentID == id
        row.sidebarCell?.show(item.entry, current: row.current, cut: item.space === cutSpace && cutIDs.contains(id))
    }

    func reload(_ entries: [WorkspaceEntry], currentID: String?, selectID: String?) {
        self.currentID = currentID
        active.update(entries)
        if let shortcutDocument {
            self.shortcutDocument = selectID == nil ? active.items[shortcutDocument.id]?.entry : nil
        }
        reloadTree(selectID: selectID)
    }

    func reloadTree(selectID: String?, expandRoot: Bool = false) {
        let restore = prepareEditorForReload()
        defer { restore?() }
        let selected: [Any]
        if let selectID, activeSpaceVisible { selected = active.items[selectID].map { [$0] } ?? [] }
        else { selected = tree.selectedRowIndexes.compactMap(node(at:)) }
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
            if selectID != nil, let item = selected.first as? SidebarItem, item.space === active {
                expandPath(in: active, parent: item.entry.parent)
            }
        }
        restoreSelection(selected)
        if selectID != nil, tree.selectedRow >= 0 { tree.revealName(at: tree.selectedRow) }
    }

    private func item(at row: Int) -> SidebarItem? { node(at: row) as? SidebarItem }

    func node(at row: Int) -> Any? { tree.node(at: row) }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let row = tree.makeSidebarRow(owner: self)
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
        if let edit = nameEdit, edit.displays(item) { return edit.editor }
        let cell = tree.makeView(withIdentifier: SidebarCell.key, owner: self) as? SidebarCell ?? SidebarCell()
        if let organization = item as? SidebarOrganization {
            cell.showOrganization(organization.title, personal: organization.personal)
        } else if let space = item as? SidebarSpace {
            cell.showSpace(space, name: space.choice?.name ?? name, current: space === active, offline: offline)
        } else if let notice = item as? SidebarNotice {
            cell.showNotice(notice)
        } else if let item = item as? SidebarItem {
            let isActive = item.space === active
            cell.show(item.entry, current: isActive && currentID == item.entry.id,
                      cut: item.space === cutSpace && cutIDs.contains(item.entry.id))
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

    func activate(row: Int, by input: SidebarOutline.Activation = .click) {
        guard let node = node(at: row) else { return }
        if let edit = nameEdit, edit.displays(node) {
            edit.editor.focus()
            return
        }
        if input == .space, (node as? SidebarItem)?.entry.kind != .document { return }
        if tree.isExpandable(node) {
            guard input != .doubleClick else { return }
            tree.toggleBranch(node)
            return
        }
        guard let item = node as? SidebarItem, item.entry.kind == .document || input != .click else { return }
        let action: WorkspaceAction = item.entry.kind == .document && input == .doubleClick ? .keepOpen : .open
        let keepFocus = input == .space || input == .click
        if item.space === active {
            onAction?(action, item.entry)
            if keepFocus { window?.makeFirstResponder(tree) }
        } else if let choice = item.space?.choice {
            onSpaceAction?(choice, action, item.entry, keepFocus)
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
        let restore = prepareEditorForReload()
        defer { restore?() }
        let selected = tree.selectedRowIndexes.compactMap(node(at:))
        group.update(entries, message: error ?? "빈 워크스페이스", failed: error != nil)
        let origin = scroll.documentVisibleRect.origin
        tree.changeBranches {
            tree.reloadContents(of: group)
            tree.restoreExpansion(of: group)
        }
        restoringSelection = true
        restoreSelection(selected)
        restoringSelection = false
        tree.scroll(origin)
    }

    func isExpanded(_ choice: WorkspaceChoice) -> Bool {
        guard let group = spaces[choice.id] else { return false }
        return tree.isItemExpanded(group)
    }
}
