import AppKit

extension WorkspaceSidebar {
    static let dragType = NSPasteboard.PasteboardType("app.r6.workspace-entry")

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard nameEdit?.displays(item) != true, let node = item as? SidebarItem, node.space === active,
              node.entry.kind == .document || (canOrganize && onMove != nil) else { return nil }
        let writer = NSPasteboardItem()
        let key = [activeSpaceID ?? "", node.entry.id]
        return writer.setPropertyList(key, forType: Self.dragType) ? writer : nil
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem: Any?, proposedChildIndex: Int) -> NSDragOperation {
        // Names determine order. Even at row edges, highlight the folder instead of an insertion line.
        let point = tree.convert(info.draggingLocation, from: nil)
        guard tree.visibleRect.contains(point) else { return [] }
        let folder = node(at: tree.row(at: point))
        guard source(info, movingTo: folder) != nil else { return [] }
        tree.setDropItem(folder, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return .move
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool {
        guard index == NSOutlineViewDropOnItemIndex else { return false }
        return move(info, to: item)
    }

    func acceptsRootDrop(_ info: NSDraggingInfo) -> Bool {
        source(info, movingTo: nil) != nil
    }

    func dropAtRoot(_ info: NSDraggingInfo) -> Bool {
        move(info, to: nil)
    }

    private func move(_ info: NSDraggingInfo, to folder: Any?) -> Bool {
        guard let onMove, let entry = source(info, movingTo: folder) else { return false }
        onMove(entry, (folder as? SidebarItem)?.entry.id)
        return true
    }

    private func source(_ info: NSDraggingInfo, movingTo destination: Any?) -> WorkspaceEntry? {
        let folder = destination as? SidebarItem
        if let destination, folder == nil && (destination as? SidebarSpace) !== active { return nil }
        let items = active.items
        guard canOrganize, activeSpaceVisible, onMove != nil, (info.draggingSource as? NSOutlineView) === tree,
              info.draggingSourceOperationMask.contains(.move),
              let key = info.draggingPasteboard.propertyList(forType: Self.dragType) as? [String],
              key.count == 2, key.first == (activeSpaceID ?? ""), let id = key.last,
              let entry = items[id]?.entry, entry.parent != folder?.entry.id else { return nil }
        if let folder {
            guard items[folder.entry.id] === folder, entry.isPrivateEntry || !folder.entry.isPrivateEntry else { return nil }
        }
        if active.children[folder?.entry.id]?.contains(where: { $0.entry.name == entry.name }) == true { return nil }
        var ancestor = folder?.entry.id
        for _ in items.indices {
            guard let parent = ancestor else { return entry }
            guard parent != id, let container = items[parent]?.entry, container.kind == .folder else { return nil }
            ancestor = container.parent
        }
        return nil
    }
}
