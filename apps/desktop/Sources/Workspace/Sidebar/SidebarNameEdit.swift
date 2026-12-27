import AppKit

/// Only a creation adds a child. A rename keeps the original node, including any open descendants.
@MainActor
final class SidebarNameEdit: NSObject {
    enum Target {
        case entry(SidebarSpace, parent: String?, replacing: String?)
        case workspace(SidebarOrganization, replacing: SidebarSpace?)
    }

    let target: Target
    let editor: InlineNameEditor
    let initialName: String
    weak var previousResponder: NSView?
    let previousOrigin: NSPoint

    init(_ target: Target, editor: InlineNameEditor, tree: SidebarTree) {
        self.target = target
        self.editor = editor
        initialName = editor.field.stringValue
        previousResponder = tree.window?.firstResponder as? NSView
        previousOrigin = tree.visibleRect.origin
    }

    // A preview can release and reload all its items while a draft is unfocused.
    var node: NSObject {
        switch target {
        case .workspace(_, let space): return space ?? self
        case .entry(let space, _, let id):
            if let id, let item = space.items[id] { return item }
            return self
        }
    }

    func displays(_ item: Any) -> Bool { item as AnyObject === node }

    func insertsBelow(_ item: Any?) -> Bool {
        guard node === self else { return false }
        switch target {
        case .workspace(let organization, _):
            return item as? SidebarOrganization === organization
        case .entry(let space, let parent, _):
            if let parent, let folder = space.items[parent] { return item as? SidebarItem === folder }
            if space.choice == nil { return item == nil }
            return item as? SidebarSpace === space
        }
    }
}

extension WorkspaceSidebar {
    var editing: InlineNameEditor? { nameEdit?.editor }

    func editEntry(in choice: WorkspaceChoice?, parent: String?, replacing: WorkspaceEntry?, editor: InlineNameEditor) {
        guard !resumeEditing() else { return }
        let space: SidebarSpace
        if let choice {
            guard let target = spaces[choice.id], target.choice?.organizationID == choice.organizationID else { return }
            space = target
        } else {
            guard activeSpaceVisible else { return }
            space = active
        }
        beginEditing(.entry(space, parent: parent, replacing: replacing?.id), editor: editor)
    }

    func editWorkspace(in id: String, replacing: String?, editor: InlineNameEditor) {
        guard !resumeEditing(), let root = roots.first(where: { $0.id == id }) else { return }
        let target = replacing.flatMap { spaces[$0] }
        if replacing != nil, target?.choice?.organizationID != id { return }
        beginEditing(.workspace(root, replacing: target), editor: editor)
    }

    @discardableResult
    func resumeEditing() -> Bool {
        guard let edit = nameEdit else { return false }
        if edit.editor.isBusy { return true }
        let field = edit.editor.field
        let text = field.currentEditor()?.string ?? field.stringValue
        if text == edit.initialName || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            finishEditing(edit.editor)
            return false
        }
        reveal(edit)
        return true
    }

    private func beginEditing(_ target: SidebarNameEdit.Target, editor: InlineNameEditor) {
        let edit = SidebarNameEdit(target, editor: editor, tree: tree)
        nameEdit = edit
        editor.onCancel = { [weak self, weak edit] in
            guard let self, let edit, nameEdit === edit else { return }
            finishEditing(edit.editor)
            guard !edit.editor.cancellingOnBlur else { return }
            tree.scroll(edit.previousOrigin)
            if let previous = edit.previousResponder, previous.window === window, !previous.isHiddenOrHasHiddenAncestor {
                window?.makeFirstResponder(previous)
            } else {
                window?.makeFirstResponder(tree)
            }
        }
        editor.onHeightChange = { [weak self, weak edit] in
            guard let self, let edit, nameEdit === edit else { return }
            updateEditorHeight()
        }
        reloadTree(selectID: nil)
        reveal(edit)
    }

    func finishEditing(_ editor: InlineNameEditor) {
        guard editing === editor else { return }
        editor.suppressBlur = true
        nameEdit = nil
        reloadTree(selectID: nil)
    }

    private func reveal(_ edit: SidebarNameEdit) {
        tree.changeBranches {
            switch edit.target {
            case .workspace(let root, _):
                tree.expandItem(root)
            case .entry(let space, let parent, _):
                if let root = roots.first(where: { $0.id == space.choice?.organizationID }) {
                    tree.expandItem(root)
                    tree.expandItem(space)
                }
                let folder = (edit.node as? SidebarItem).map { $0.entry.parent } ?? parent
                expandPath(in: space, parent: folder)
            }
        }
        let row = tree.row(forItem: edit.node)
        guard row >= 0 else { return }
        tree.revealName(at: row)
        _ = tree.view(atColumn: 0, row: row, makeIfNecessary: true)
        edit.editor.focus()
    }

    func updateEditorHeight() {
        guard let edit = nameEdit else { return }
        let row = tree.row(forItem: edit.node)
        guard row >= 0 else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            tree.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row))
        }
    }

    func prepareEditorForReload() -> (() -> Void)? {
        guard let edit = nameEdit else { return nil }
        switch edit.target {
        case .workspace(let root, let space):
            if !roots.contains(root) || (space != nil && !root.spaces.contains { $0 === space }) {
                nameEdit = nil
                return nil
            }
        case .entry(let space, _, _):
            if let id = space.choice?.id, spaces[id] !== space {
                nameEdit = nil
                return nil
            }
        }
        guard !edit.editor.isBusy, !edit.editor.suppressBlur,
              let input = edit.editor.field.currentEditor(), input === window?.firstResponder else { return nil }
        let range = input.selectedRange
        edit.editor.suppressBlur = true
        return { [self] in
            edit.editor.suppressBlur = false
            guard edit === nameEdit, edit.editor.field.currentEditor() == nil else { return }
            reveal(edit)
            if let field = edit.editor.field.currentEditor(), NSMaxRange(range) <= field.string.utf16.count {
                field.selectedRange = range
            }
        }
    }
}
