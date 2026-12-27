import AppKit

extension WorkspaceSidebar {
    func expandPath(in space: SidebarSpace, parent: String?) {
        var path: [SidebarItem] = []
        var next = parent
        while let id = next, let folder = space.items[id], path.count < space.items.count {
            path.append(folder)
            next = folder.entry.parent
        }
        for folder in path.reversed() { tree.expandItem(folder) }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        let extra = nameEdit?.insertsBelow(item) == true ? 1 : 0
        if let organization = item as? SidebarOrganization { return max(1, organization.spaces.count + extra) }
        if let group = item as? SidebarSpace { return max(1, (group.children[nil]?.count ?? 0) + extra) }
        if let item = item as? SidebarItem { return (item.space?.children[item.entry.id]?.count ?? 0) + extra }
        if activeSpaceID == nil { return (active.children[nil]?.count ?? 0) + extra }
        return max(1, roots.count)
    }

    // Keep uncommitted names out of the sorted store entries and replace an empty parent's notice.
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        var index = index
        if let edit = nameEdit, edit.insertsBelow(item) {
            if index == 0 { return edit }
            index -= 1
        }
        // AppKit asks for one child at a time. Upcasting the entire array here is quadratic.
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
        !(item is SidebarNotice) && nameEdit?.displays(item) != true
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        guard let edit = nameEdit, edit.displays(item) else { return SidebarLayout.rowHeight }
        let level = max(0, tree.level(forItem: item))
        let width = tree.bounds.width - SidebarLayout.leading - CGFloat(level) * tree.indentationPerLevel - 6
        return edit.editor.height(for: max(1, width))
    }
}
