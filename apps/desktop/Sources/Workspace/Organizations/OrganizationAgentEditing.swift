import AppKit

struct PendingAgentEdits {
    let target: OrganizationSidebar.Target
    let selectedOrganizationID: String?
    let fields: OrganizationAgentForm.Edits
}

extension OrganizationSidebar {
    func beginAgentEdit(_ target: Target) {
        guard isCurrent(target), canManage(target.group), let window, window.attachedSheet == nil else { return }
        if draft?.target?.agent?.id != target.agent?.id { suspendAgentSettings() }
        if let draft { return reveal(draft) }
        let saved = target.agent.flatMap { agentEdits.removeValue(forKey: $0.id) }
        // Retain the original revision. A refresh must not authorize overwriting another edit.
        let original = saved?.target ?? target
        let form = OrganizationAgentForm(group: title(for: target.group), agent: original.agent, edits: saved?.fields)
        beginEdit(form, target: original)
        if original.agent?.revision != target.agent?.revision {
            form.showError("다른 곳에서 설정을 변경했습니다. 초안을 확인한 뒤 취소하고 다시 열어 주세요.")
        }
    }

    func suspendAgentSettings() {
        guard let draft, let popover = draft.popover, let target = draft.target, let agent = target.agent else { return }
        if let fields = popover.form.edits {
            agentEdits[agent.id] = PendingAgentEdits(target: target, selectedOrganizationID: draft.selectedOrganizationID,
                                                    fields: fields)
        }
        self.draft = nil
    }

    func checkAgentSettingsAccess(in library: WorkspaceLibrary) {
        if library.offline { suspendAgentSettings() }
        agentEdits = agentEdits.filter { _, saved in
            saved.target.library === library && saved.selectedOrganizationID == panel?.organizationID &&
                library.profile.managedOrganization(saved.target.group.id) == saved.target.group
        }
    }

    func keepAgentSettings(in group: String, agents: [OrganizationAgent]) {
        func removed(_ target: Target) -> Bool {
            guard target.group.id == group, let agent = target.agent else { return false }
            return !agents.contains { $0.id == agent.id }
        }
        if let target = draft?.target, removed(target) { draft = nil }
        agentEdits = agentEdits.filter { !removed($0.value.target) }
    }

    func showAgentSettings(_ popover: AgentSettingsPopover, for draft: OrganizationDraft) {
        guard let row = agentRow(for: draft), tree.window?.isVisible == true else {
            suspendAgentSettings()
            return
        }
        tree.scrollRowToVisible(row)
        let rect = tree.rect(ofRow: row)
        guard rect.intersects(tree.visibleRect) else {
            suspendAgentSettings()
            return
        }
        popover.onClose = { [weak self, weak draft] in
            guard let self, let draft, self.draft === draft else { return }
            suspendAgentSettings()
        }
        if !popover.isShown {
            popover.show(relativeTo: rect, of: tree, preferredEdge: SidebarLayout.popoverEdge(for: tree))
        }
        guard popover.isShown else {
            suspendAgentSettings()
            return
        }
        popover.form.layoutSubtreeIfNeeded()
        popover.form.focus()
    }

    func focusAgentRow(for draft: OrganizationDraft) {
        guard let row = agentRow(for: draft) else { return }
        tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tree.scrollRowToVisible(row)
        window?.makeFirstResponder(tree)
    }

    func reanchorAgentSettings() {
        guard let draft, let popover = draft.popover, popover.isShown,
              let target = draft.target, let branch = branch(for: target.group), branch.reading == nil else { return }
        guard let row = agentRow(for: draft) else {
            suspendAgentSettings()
            return
        }
        tree.scrollRowToVisible(row)
        let rect = tree.rect(ofRow: row)
        if rect != popover.positioningRect { popover.positioningRect = rect }
    }

    private func agentRow(for draft: OrganizationDraft) -> Int? {
        guard let target = draft.target, let agent = target.agent,
              let current = branch(for: target.group)?.agents.first(where: { $0.id == agent.id }) else { return nil }
        let row = tree.row(forItem: current)
        return row >= 0 ? row : nil
    }
}
