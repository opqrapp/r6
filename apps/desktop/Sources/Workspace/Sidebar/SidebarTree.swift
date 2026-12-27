import AppKit

final class SidebarTree: NSOutlineView {
    // Even with legacy scrollers, leave room for a disclosure, icon and a readable name.
    private static let revealWidth: CGFloat = 130
    weak var sidebar: WorkspaceSidebar?
    private(set) var reloadingItems = false
    private var changingBranches = false
    // Only expanded branches participate in sizing, even when thousands of siblings are visible.
    private var expanded: [Int: Set<NSObject>] = [:]
    private(set) var hasFocus = false
    private var hovered = false
    var showsGuides: Bool { hovered || hasFocus }

    func install(in owner: WorkspaceSidebar, scroll: NSScrollView) {
        scroll.frame = owner.bounds
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = self
        owner.addSubview(scroll)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry"))
        column.resizingMask = .autoresizingMask
        column.minWidth = 0
        addTableColumn(column)
        outlineTableColumn = column
        autoresizesOutlineColumn = false
        headerView = nil
        style = .fullWidth
        intercellSpacing = .zero
        backgroundColor = .clear
        rowHeight = SidebarLayout.rowHeight
        indentationPerLevel = SidebarLayout.indent
        allowsEmptySelection = true
        setAccessibilityLabel("파일 탐색기")
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.inVisibleRect, .mouseEnteredAndExited,
                                                             .activeInKeyWindow], owner: self, userInfo: nil))
    }

    // Multiple nested expand/collapse notifications must only resize the scroll view once.
    func changeBranches(_ change: () -> Void) {
        if changingBranches { change(); return }
        changingBranches = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            change()
            fitColumn()
        }
        changingBranches = false
    }

    override func expandItem(_ item: Any?, expandChildren: Bool) {
        changeBranches { super.expandItem(item, expandChildren: expandChildren) }
    }

    override func collapseItem(_ item: Any?, collapseChildren: Bool) {
        changeBranches { super.collapseItem(item, collapseChildren: collapseChildren) }
    }

    // Reloading can move or delete an expanded branch without a collapse notification.
    func reloadContents(of space: SidebarSpace? = nil) {
        reloadingItems = true
        defer { reloadingItems = false }
        if let space { reloadItem(space, reloadChildren: true) }
        else { reloadData() }
        let previous = expanded
        expanded = [:]
        for nodes in previous.values {
            for node in nodes where isItemExpanded(node) {
                let depth = level(forItem: node)
                if depth >= 0 { expanded[depth, default: []].insert(node) }
            }
        }
    }

    func rememberExpansion(of node: NSObject) {
        let depth = level(forItem: node)
        guard depth >= 0, depth < numberOfRows else { return }
        expanded[depth]?.remove(node)
        if expanded[depth]?.isEmpty == true { expanded[depth] = nil }
        if let organization = node as? SidebarOrganization {
            organization.expandedSpaces = Set(organization.spaces.compactMap {
                isItemExpanded($0) ? $0.choice?.id : nil
            })
            return
        }
        let folder = node as? SidebarItem
        guard let space = (node as? SidebarSpace) ?? folder?.space, !space.items.isEmpty else { return }
        let parent = folder?.entry.id
        guard let siblings = space.children[parent], let open = expanded[depth + 1] else {
            space.expandedChildren[parent] = nil
            return
        }
        // Inspect the smaller set. A large folder is often full of closed branches.
        var ids = Set<String>()
        if open.count < siblings.count {
            for case let child as SidebarItem in open where child.space === space && child.entry.parent == parent {
                ids.insert(child.entry.id)
            }
        } else {
            for child in siblings where open.contains(child) { ids.insert(child.entry.id) }
        }
        space.expandedChildren[parent] = ids.isEmpty ? nil : ids
    }

    func restoreExpansion(of node: NSObject) {
        let depth = level(forItem: node)
        if depth >= 0 { expanded[depth, default: []].insert(node) }
        if let organization = node as? SidebarOrganization {
            for space in organization.spaces {
                guard let id = space.choice?.id, organization.expandedSpaces.contains(id) else { continue }
                expandItem(space)
            }
            organization.expandedSpaces.removeAll()
            return
        }
        let folder = node as? SidebarItem
        guard let space = (node as? SidebarSpace) ?? folder?.space, !space.items.isEmpty,
              let ids = space.expandedChildren.removeValue(forKey: folder?.entry.id) else { return }
        for id in ids {
            guard let child = space.items[id], child.entry.parent == folder?.entry.id,
                  child.entry.kind == .folder else { continue }
            expandItem(child)
        }
    }

    private func fitColumn() {
        guard let scroll = enclosingScrollView, let column = outlineTableColumn else { return }
        let depth = CGFloat(expanded.keys.max() ?? -1) + 1
        let width = SidebarLayout.leading + depth * indentationPerLevel + Self.revealWidth
        if width != column.minWidth { column.minWidth = width }
        // Reloading a single-column outline can reset the document frame to the clip width.
        let required = max(scroll.contentSize.width, width)
        guard frame.width != required else { return }
        frame.size.width = required
        sizeLastColumnToFit()
    }

    func revealName(at row: Int) {
        let cell = frameOfCell(atColumn: 0, row: row)
        let left = max(0, cell.minX - SidebarLayout.leading)
        scrollToVisible(NSRect(x: left, y: cell.minY, width: cell.minX - left + Self.revealWidth, height: cell.height))
    }

    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        guard row >= 0, row < numberOfRows else { return .zero }
        var frame = super.frameOfOutlineCell(atRow: row)
        guard !frame.isEmpty else { return frame }
        frame.origin.x = SidebarLayout.disclosureX + CGFloat(level(forRow: row)) * indentationPerLevel - frame.width / 2
        return frame
    }

    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        guard column == 0, row >= 0, row < numberOfRows else { return frame }
        frame.origin.x = SidebarLayout.leading + CGFloat(level(forRow: row)) * indentationPerLevel
        frame.size.width = max(0, bounds.maxX - 6 - frame.minX)
        return frame
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard numberOfRows > 0 else { return }
        let rows = rect(ofRow: 0).union(rect(ofRow: numberOfRows - 1)).intersection(visibleRect)
        if !rows.isEmpty { addCursorRect(rows, cursor: .pointingHand) }
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        if !hasFocus { refreshRows() }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        if !hasFocus { refreshRows() }
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        hasFocus = true
        refreshRows()
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        hasFocus = false
        refreshRows()
        return true
    }

    private func refreshRows() {
        enumerateAvailableRowViews { row, _ in (row as? SidebarRowView)?.updateHighlight() }
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 36, 76: sidebar?.activate(row: selectedRow, by: .enter)
        case 49: sidebar?.activate(row: selectedRow, by: .space)
        case 123: moveToParent()
        case 124: moveToChild()
        case 125: moveVertically(forward: true)
        case 126: moveVertically(forward: false)
        default: super.keyDown(with: event)
        }
    }

    private func moveToParent() {
        guard let node = sidebar?.node(at: selectedRow) else { return }
        if isItemExpanded(node) { collapseItem(node) }
        else if let parent = parent(forItem: node) { focus(row(forItem: parent)) }
    }

    private func moveToChild() {
        guard let node = sidebar?.node(at: selectedRow), isExpandable(node) else { return }
        if !isItemExpanded(node) { expandItem(node) }
        else if numberOfChildren(ofItem: node) > 0 { focus(selectedRow + 1) }
    }

    private func moveVertically(forward: Bool) {
        var index = selectedRow == -1 && !forward ? numberOfRows : selectedRow
        while forward ? index < numberOfRows - 1 : index > 0 {
            index += forward ? 1 : -1
            if !(item(atRow: index) is SidebarNotice) { focus(index); return }
        }
    }

    private func focus(_ row: Int) {
        guard row >= 0, row < numberOfRows, !(item(atRow: row) is SidebarNotice) else { return }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        revealName(at: row)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let index = event.type == .keyDown ? selectedRow : row(at: convert(event.locationInWindow, from: nil))
        return sidebar?.contextMenu(row: index)
    }
}
