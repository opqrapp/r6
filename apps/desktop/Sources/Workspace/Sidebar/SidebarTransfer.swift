import AppKit

struct SidebarTransfer {
    let source: SidebarSpace
    let entries: [WorkspaceEntry]
    let target: SidebarSpace
    let folder: WorkspaceEntry?
    let move: Bool
}

extension WorkspaceSidebar {
    func restoreSelection(_ nodes: [Any]) {
        let rows = IndexSet(nodes.map { tree.row(forItem: $0) }.filter { $0 >= 0 })
        if rows.isEmpty { tree.deselectAll(nil) }
        else if rows != tree.selectedRowIndexes { tree.selectRowIndexes(rows, byExtendingSelection: false) }
    }

    func canTransfer(from source: SidebarSpace, to target: SidebarSpace) -> Bool {
        guard source !== target, let from = source.choice, let to = target.choice,
              from.id != to.id, spaces[from.id] === source, spaces[to.id] === target,
              from.copy?.isRecovery != true, to.copy?.isRecovery != true else { return false }
        return onTransfer != nil && canOrganize(source) && canOrganize(target)
    }

    func transfer(_ request: SidebarTransfer, completion: @escaping (Bool) -> Void) {
        guard let onTransfer, canTransfer(from: request.source, to: request.target),
              !request.entries.isEmpty, !resumeEditing() else { completion(false); return }
        let selected = tree.selectedRowIndexes.compactMap(node(at:))
        let origin = tree.dragOrigin ?? tree.visibleRect.origin
        let focus = window?.firstResponder as? NSView
        onTransfer(request) { [weak self, weak focus] success in
            defer { completion(success) }
            guard let self, !success, let window, editing == nil else { return }
            restoreSelection(selected)
            tree.scroll(origin)
            if let focus, focus.window === window, !focus.isHiddenOrHasHiddenAncestor {
                window.makeFirstResponder(focus)
            }
        }
    }

    // Reveal only the destination rows. Selecting them must not open a document or replace a tab.
    func selectTransferredEntries(_ ids: [String], in spaceID: String, entries: [WorkspaceEntry]) {
        guard let space = spaces[spaceID], let choice = space.choice,
              let root = roots.first(where: { $0.id == choice.organizationID }),
              !ids.isEmpty, editing == nil else { return }
        tree.changeBranches {
            tree.expandItem(root)
            tree.expandItem(space)
        }
        if space === active {
            space.update(entries)
            reloadTree(selectID: nil)
        } else {
            // A preview requested when expanding the root could otherwise replace the committed list.
            onCollapse?(choice)
            setPreview(entries, for: spaceID)
        }
        let nodes = ids.compactMap { space.items[$0] }
        guard nodes.count == ids.count else { return }
        tree.changeBranches {
            for parent in Set(nodes.compactMap({ $0.entry.parent })) { expandPath(in: space, parent: parent) }
        }
        shortcutDocument = nil
        restoreSelection(nodes)
        if let row = tree.selectedRowIndexes.first { tree.revealName(at: row) }
        window?.makeFirstResponder(tree)
    }
}
