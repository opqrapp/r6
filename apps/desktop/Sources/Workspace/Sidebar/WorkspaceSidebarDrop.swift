import AppKit

extension WorkspaceSidebar {
    static let dragType = NSPasteboard.PasteboardType("app.r6.workspace-entry")

    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
                     willBeginAt screenPoint: NSPoint, forItems draggedItems: [Any]) {
        tree.dragOrigin = tree.visibleRect.origin
        tree.fileDrag = (session.draggingSequenceNumber, active, SidebarFileDrag(draggedItems))
    }

    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
                     endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        tree.dragOrigin = nil
        tree.fileDrag = nil
    }

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard nameEdit?.displays(item) != true, let node = item as? SidebarItem, let source = node.space else { return nil }
        let writer = NSPasteboardItem()
        let key: [String]
        if source === active, tree.numberOfSelectedRows <= 1 {
            guard node.entry.kind == .document || (canOrganize && onMove != nil) else { return nil }
            // Pane drops accept only one document from the active space.
            key = [activeSpaceID ?? "", node.entry.id]
        } else {
            guard onTransfer != nil, canOrganize(source), let choice = source.choice, let activeSpaceID else { return nil }
            key = [choice.id, node.entry.id, activeSpaceID]
        }
        return writer.setPropertyList(key, forType: Self.dragType) ? writer : nil
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem: Any?, proposedChildIndex: Int) -> NSDragOperation {
        // Names determine order. Even at row edges, highlight the folder instead of an insertion line.
        let point = tree.convert(info.draggingLocation, from: nil)
        guard tree.visibleRect.contains(point) else { return [] }
        let row = node(at: tree.row(at: point))
        guard let request = dropRequest(info, to: row) else { return [] }
        let highlight: Any?
        if let folder = request.folder { highlight = request.target.items[folder.id] }
        else { highlight = request.target.choice == nil ? nil : request.target }
        tree.setDropItem(highlight, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return request.move ? .move : .copy
    }

    func outlineView(_ outlineView: NSOutlineView, updateDraggingItemsForDrag info: NSDraggingInfo) {
        info.numberOfValidItemsForDrop = fileDrag(info)?.entries.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool {
        guard index == NSOutlineViewDropOnItemIndex else { return false }
        return performDrop(info, to: item)
    }

    func acceptsRootDrop(_ info: NSDraggingInfo) -> Bool {
        dropRequest(info, to: nil) != nil
    }

    func dropAtRoot(_ info: NSDraggingInfo) -> Bool {
        performDrop(info, to: nil)
    }

    private func performDrop(_ info: NSDraggingInfo, to folder: Any?) -> Bool {
        guard let request = dropRequest(info, to: folder) else { return false }
        if request.source !== request.target {
            transfer(request) { _ in }
        } else {
            guard let onMove, let entry = request.entries.first else { return false }
            onMove(entry, request.folder?.id)
        }
        return true
    }

    private func dropRequest(_ info: NSDraggingInfo, to destination: Any?) -> SidebarTransfer? {
        guard let drag = fileDrag(info) else { return nil }
        let row: Any?
        if let notice = destination as? SidebarNotice {
            guard !notice.failed, let space = tree.parent(forItem: notice) as? SidebarSpace,
                  space.notice === notice else { return nil }
            row = space
        } else {
            row = destination
        }
        if let row, nameEdit?.displays(row) == true { return nil }
        guard let (target, folder) = drag.destination(row, active: active) else { return nil }
        let source: SidebarSpace
        if info.draggingSource as? SidebarTree === tree {
            source = drag.source
        } else {
            // Each window owns its tree nodes. Resolve the source in the receiving catalog.
            guard let from = drag.source.choice, from.copy?.isRecovery != true,
                  let local = spaces[from.id], local.choice?.organizationID == from.organizationID,
                  local !== target else { return nil }
            source = local
        }
        let operation = drag.operation(mask: info.draggingSourceOperationMask,
                                       option: NSEvent.modifierFlags.contains(.option), across: source !== target)
        guard !operation.isEmpty else { return nil }
        if source === target {
            guard source === active, onMove != nil, drag.entries.count == 1,
                  allowsMove(drag.entries[0], to: folder?.entry.id) else { return nil }
        } else if !canTransfer(from: source, to: target) { return nil }
        return SidebarTransfer(source: source, entries: drag.entries, target: target,
                               folder: folder?.entry, move: operation == .move)
    }

    private func allowsMove(_ entry: WorkspaceEntry, to folder: String?) -> Bool {
        guard entry.parent != folder,
              active.children[folder]?.contains(where: { $0.entry.name == entry.name }) != true else { return false }
        var ancestor = folder
        for _ in active.items.indices {
            guard let parent = ancestor else { return true }
            guard parent != entry.id, let container = active.items[parent]?.entry, container.kind == .folder else {
                return false
            }
            ancestor = container.parent
        }
        return false
    }
}
