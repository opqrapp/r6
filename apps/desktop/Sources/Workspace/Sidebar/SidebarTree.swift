import AppKit

final class SidebarTree: SidebarOutline {
    // Even with legacy scrollers, leave room for a disclosure, icon and a readable name.
    private static let revealWidth: CGFloat = 130
    weak var sidebar: WorkspaceSidebar?
    private(set) var reloadingItems = false
    private var changingBranches = false
    // Only expanded branches participate in sizing, even when thousands of siblings are visible.
    private var expanded: [Int: Set<NSObject>] = [:]

    func install(in owner: WorkspaceSidebar, scroll: NSScrollView) {
        scroll.frame = owner.bounds
        scroll.autoresizingMask = [.width, .height]
        scroll.hasHorizontalScroller = true
        install(in: scroll, columnID: "entry", label: "파일 탐색기")
        owner.addSubview(scroll)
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

    override func revealName(at row: Int) {
        let cell = frameOfCell(atColumn: 0, row: row)
        let left = max(0, cell.minX - SidebarLayout.leading)
        scrollToVisible(NSRect(x: left, y: cell.minY, width: cell.minX - left + Self.revealWidth, height: cell.height))
    }

    override func activate(row: Int, by input: Activation) {
        if input == .click, row < 0 {
            sidebar?.selectRoot()
            return
        }
        sidebar?.activate(row: row, by: input)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let index = event.type == .keyDown ? selectedRow : row(at: convert(event.locationInWindow, from: nil))
        return sidebar?.contextMenu(row: index)
    }
}
