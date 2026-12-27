import AppKit

// The same item survives roster refreshes only while its popover is open.
@MainActor
final class InvitationStart: NSObject {
    let attempt = UUID()
    let group: AccountOrganization
    let popover = InvitationPopover()

    init(_ group: AccountOrganization) {
        self.group = group
    }
}

extension OrganizationSidebar {
    var hasInvitationDrafts: Bool {
        if !invitationDrafts.isEmpty { return true }
        guard let popover = composing?.popover else { return false }
        return !popover.emailField.stringValue.isEmpty || !popover.messageField.string.isEmpty
    }

    func startInvitation(in group: AccountOrganization) {
        guard composing == nil, canManage(group), canChange(group), let library = panel?.explorerLibrary,
              panel?.controller?.isPanelVisible(.organizations) == true, let window, window.attachedSheet == nil,
              let branch = branch(for: group) else { return }
        layoutSubtreeIfNeeded()
        tree.expandItem(branch)
        let start = InvitationStart(group)
        invitationLibrary = library
        composing = start
        tree.update { tree.reloadItem(branch, reloadChildren: true) }
        guard let rect = invitationRect(start) else {
            removeInvitationRow(start, returnFocus: false)
            return
        }

        let popover = start.popover
        popover.onClose = { [weak self, weak start] returnFocus in
            guard let self, let start, composing === start else { return }
            dismissInvitation(keepingDraft: true, returnFocus: returnFocus)
        }
        popover.onSend = { [weak self, weak start] email, message in
            guard let self, let start, composing === start, !start.popover.isBusy else { return }
            sendInvitation(email, message: message, from: start)
        }
        let draft = invitationDrafts[group.id]
        popover.present(relativeTo: tree, rect: rect, organization: title(for: group), inviter: library.profile.email,
                        email: draft?.email ?? "", message: draft?.message ?? "")
        if !popover.isShown && composing === start { removeInvitationRow(start, returnFocus: false) }
    }

    private func sendInvitation(_ email: String, message: String, from start: InvitationStart) {
        let group = start.group
        let popover = start.popover
        guard let panel, panel.controller?.isPanelVisible(.organizations) == true,
              let library = invitationLibrary, library === panel.explorerLibrary,
              canManage(group), canChange(group), let branch = branch(for: group) else {
            popover.showError("조직과 권한을 확인할 수 없습니다. 목록을 새로 고쳐 주세요.")
            return
        }
        func matches(_ address: String) -> Bool { address.caseInsensitiveCompare(email) == .orderedSame }
        if branch.people.contains(where: { matches($0.member.email) }) {
            popover.showError("이미 조직에 참여한 멤버입니다.")
            return
        }
        if branch.pending.contains(where: { matches($0.invitation.email) }) {
            popover.showError("이미 초대했습니다. 대기 중인 초대에서 메일을 다시 보낼 수 있습니다.")
            return
        }
        popover.isBusy = true
        let attempt = start.attempt
        panel.submitInline(.manage(.invite(email, message: message, to: group))) { [weak self, weak popover] error in
            guard let self else { return }
            // Hiding the panel while sending stores this draft. Preserve any newer invitation.
            if error == nil, invitationDrafts[group.id]?.attempt == attempt {
                invitationDrafts[group.id] = nil
            }
            guard let popover, composing?.popover === popover else { return }
            if let error { popover.showError(error.localizedDescription) }
            else { dismissInvitation(keepingDraft: false, returnFocus: true) }
        }
    }

    func dismissInvitation(keepingDraft: Bool, returnFocus: Bool = false) {
        guard let start = composing else { return }
        let address = start.popover.emailField.stringValue
        let message = start.popover.messageField.string
        let hasDraft = keepingDraft && (!address.isEmpty || !message.isEmpty)
        invitationDrafts[start.group.id] = hasDraft ? (start.attempt, address, message) : nil
        removeInvitationRow(start, returnFocus: returnFocus)
    }

    private func removeInvitationRow(_ start: InvitationStart, returnFocus: Bool) {
        assert(composing === start)
        composing = nil
        start.popover.dismiss()
        guard let branch = branch(for: start.group) else { return }
        tree.update { tree.reloadItem(branch, reloadChildren: true) }
        let row = tree.row(forItem: branch)
        guard returnFocus, row >= 0 else { return }
        tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        window?.makeFirstResponder(tree)
    }

    // A catalog refresh can rebuild rows or remove the administrator's permissions.
    func checkInvitationAccess(in library: WorkspaceLibrary) {
        guard composing != nil || !invitationDrafts.isEmpty else { return }
        guard invitationLibrary === library else {
            dismissInvitation(keepingDraft: false)
            invitationDrafts.removeAll()
            return
        }
        let profile = library.profile
        if let group = composing?.group {
            if profile.managedOrganization(group.id) != group { dismissInvitation(keepingDraft: false) }
            else if library.offline { dismissInvitation(keepingDraft: true) }
        }
        invitationDrafts = invitationDrafts.filter { profile.managedOrganization($0.key) != nil }
    }

    func reanchorInvitation() {
        guard let start = composing, start.popover.isShown else { return }
        guard let rect = invitationRect(start) else {
            dismissInvitation(keepingDraft: true)
            return
        }
        start.popover.reanchor(to: rect)
    }

    private func invitationRect(_ start: InvitationStart) -> NSRect? {
        let row = tree.row(forItem: start)
        guard row >= 0 else { return nil }
        tree.scrollRowToVisible(row)
        return tree.rect(ofRow: row)
    }
}
