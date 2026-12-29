import AppKit

/// The drag session owns the list. A preview can reload, or AppKit can change the
/// selection while hovering over a collapsed folder in another workspace.
struct SidebarFileDrag {
    let source: SidebarSpace
    let entries: [WorkspaceEntry]

    init?(_ items: [Any]) {
        guard let nodes = items as? [SidebarItem], let space = nodes.first?.space,
              nodes.allSatisfy({ $0.space === space && space.items[$0.entry.id] === $0 }),
              Set(nodes.map { $0.entry.id }).count == nodes.count else { return nil }
        source = space
        entries = nodes.map(\.entry)
    }

    func operation(mask: NSDragOperation, option: Bool, across: Bool) -> NSDragOperation {
        if across, mask.contains(.copy), option || !mask.contains(.move) { return .copy }
        return mask.contains(.move) && !option ? .move : []
    }

    /// Resolve a drop on a file to its enclosing folder only across workspace boundaries.
    func destination(_ item: Any?, active: SidebarSpace) -> (SidebarSpace, SidebarItem?)? {
        if let space = item as? SidebarSpace { return (space, nil) }
        if item == nil { return (active, nil) }
        guard let node = item as? SidebarItem, let space = node.space,
              space.items[node.entry.id] === node else { return nil }
        if node.entry.kind == .folder { return (space, node) }
        guard space !== source, space.choice?.id != source.choice?.id else { return nil }
        guard let id = node.entry.parent else { return (space, nil) }
        guard let parent = space.items[id], parent.entry.kind == .folder else { return nil }
        return (space, parent)
    }
}

extension WorkspaceSidebar {
    func fileDrag(_ info: NSDraggingInfo) -> SidebarFileDrag? {
        guard let origin = (info.draggingSource as? SidebarTree)?.sidebar else { return nil }
        if origin !== self {
            // The approval demo hosts two independent accounts in one process.
            guard let from = origin.window?.windowController as? WorkspaceWindow,
                  let to = window?.windowController as? WorkspaceWindow,
                  let app = from.finding.application, app === to.finding.application,
                  let library = app.current, from.panel.explorerLibrary === library,
                  to.panel.explorerLibrary === library else { return nil }
        }
        let drag: SidebarFileDrag
        if let session = origin.tree.fileDrag {
            guard session.sequence == info.draggingSequenceNumber, session.active === origin.active,
                  let captured = session.selection else { return nil }
            drag = captured
        } else {
            guard origin === self, let decoded = pasteboardDrag(info.draggingPasteboard) else { return nil }
            drag = decoded
        }
        guard origin.canOrganize(drag.source) else { return nil }
        for entry in drag.entries {
            if let node = drag.source.items[entry.id] {
                guard origin.nameEdit?.displays(node) != true, entry.matchesExplorerItem(node.entry) else { return nil }
            } else if drag.source === origin.active || !drag.source.items.isEmpty {
                return nil
            }
        }
        return drag
    }

    // Outline views can also provide writers directly without a local session callback.
    private func pasteboardDrag(_ board: NSPasteboard) -> SidebarFileDrag? {
        guard let items = board.pasteboardItems, !items.isEmpty else { return nil }
        var nodes = [SidebarItem]()
        for item in items {
            guard let key = item.propertyList(forType: Self.dragType) as? [String],
                  (key.count == 2 && key[0] == (activeSpaceID ?? "")) || (key.count == 3 && key[2] == activeSpaceID),
                  let origin = key.count == 2 ? active : spaces[key[0]],
                  let node = origin.items[key[1]] else { return nil }
            nodes.append(node)
        }
        return SidebarFileDrag(nodes)
    }
}
