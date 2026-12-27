import AppKit

@MainActor
protocol OrganizationEditor: NSView {
    var isBusy: Bool { get set }
    var onCancel: (() -> Void)? { get set }
    var onHeightChange: (() -> Void)? { get set }
    func height(for width: CGFloat) -> CGFloat
    func focus()
    func showError(_ message: String)
}

extension InlineNameEditor: OrganizationEditor {}

// Keep the draft separate from the roster. A refresh can replace every visible row.
@MainActor
final class OrganizationDraft: NSObject {
    let target: OrganizationSidebar.Target?
    let editor: any OrganizationEditor
    let popover: AgentSettingsPopover?
    weak var library: WorkspaceLibrary?
    var selectedOrganizationID: String?
    weak var previousFocus: NSResponder?
    weak var previousItem: NSObject?

    init(_ editor: any OrganizationEditor, target: OrganizationSidebar.Target?, library: WorkspaceLibrary) {
        self.editor = editor
        self.target = target
        self.library = library
        if target?.agent != nil, let form = editor as? OrganizationAgentForm {
            popover = AgentSettingsPopover(form: form)
        } else {
            popover = nil
        }
    }

    func index(in branch: OrganizationBranch) -> Int? {
        branch.group == target?.group && target?.agent == nil ? 0 : nil
    }

    func height(in tree: NSOutlineView) -> CGFloat {
        let indent = target == nil ? 0 : tree.indentationPerLevel
        return editor.height(for: max(0, tree.bounds.width - SidebarLayout.leading - indent - 6))
    }
}

extension OrganizationSidebar {
    func beginEdit(_ editor: any OrganizationEditor, target: Target?) {
        guard let library = panel?.explorerLibrary, !library.offline else { return }
        if let draft {
            reveal(draft)
            return
        }
        let draft = OrganizationDraft(editor, target: target, library: library)
        draft.selectedOrganizationID = panel?.organizationID
        draft.previousFocus = window?.firstResponder
        draft.previousItem = tree.node(at: tree.selectedRow) as? NSObject
        self.draft = draft
        editor.onCancel = { [weak self, weak draft] in
            guard let self, let draft, self.draft === draft, !draft.editor.isBusy else { return }
            let blur = (draft.editor as? InlineNameEditor)?.cancellingOnBlur == true
            finish(draft, restoreFocus: !blur)
        }
        editor.onHeightChange = { [weak self] in self?.resizeDraft() }
        if let field = editor as? InlineNameEditor {
            field.onSubmit = { [weak self, weak draft] value in
                guard let self, let draft else { return }
                submit(draft) { .create(try AccountAPI.organizationName(value)) }
            }
        } else if let form = editor as? OrganizationAgentForm, let target {
            form.onSubmit = { [weak self, weak draft, weak form] in
                guard let self, let draft, let form else { return }
                submit(draft) {
                    let input = try form.input()
                    if branch(for: target.group)?.agents.contains(where: {
                        $0.id != target.agent?.id && $0.name == input.name
                    }) == true {
                        throw WorkspaceIssue("이 조직에 같은 이름의 에이전트가 있습니다.")
                    }
                    return .agent(.save(input, replacing: target.agent), in: target.group)
                }
            }
        }
        if draft.popover == nil { tree.reloadData() }
        reveal(draft)
    }

    func reveal(_ draft: OrganizationDraft) {
        layoutSubtreeIfNeeded()
        if let group = draft.target?.group, let branch = branch(for: group) {
            tree.expandItem(branch)
        }
        if let popover = draft.popover {
            showAgentSettings(popover, for: draft)
            return
        }
        let row = tree.row(forItem: draft)
        guard row >= 0 else { return }
        tree.scrollRowToVisible(row)
        _ = tree.view(atColumn: 0, row: row, makeIfNecessary: true)
        draft.editor.focus()
    }

    func resizeDraft() {
        guard let draft else { return }
        if let popover = draft.popover {
            popover.resize()
            return
        }
        let row = tree.row(forItem: draft)
        guard row >= 0 else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            tree.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row))
        }
    }

    private func submit(_ draft: OrganizationDraft, change: () throws -> OrganizationChange) {
        guard self.draft === draft, !draft.editor.isBusy, let panel else { return }
        guard let library = draft.library, panel.explorerLibrary === library, !library.offline,
              isCurrent(draft.target) else {
            draft.editor.showError("조직이나 권한을 확인할 수 없습니다. 목록을 새로 고쳐 주세요.")
            return
        }
        do {
            let action = try change()
            draft.editor.isBusy = true
            panel.submitInline(.manage(action)) { [weak self, weak draft] error in
                guard let self, let draft, self.draft === draft else { return }
                if let error {
                    draft.editor.isBusy = false
                    draft.editor.showError(error.localizedDescription)
                } else {
                    finish(draft, restoreFocus: false)
                }
            }
        } catch {
            draft.editor.showError(error.localizedDescription)
        }
    }

    private func finish(_ draft: OrganizationDraft, restoreFocus: Bool) {
        self.draft = nil
        if draft.popover != nil {
            focusAgentRow(for: draft)
            return
        }
        tree.reloadData()
        guard restoreFocus else { return }
        if let item = draft.previousItem {
            let row = tree.row(forItem: item)
            if row >= 0 { tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        }
        if let view = draft.previousFocus as? NSView, view.window === window, !view.isHiddenOrHasHiddenAncestor {
            window?.makeFirstResponder(view)
        } else {
            window?.makeFirstResponder(tree)
        }
    }
}
