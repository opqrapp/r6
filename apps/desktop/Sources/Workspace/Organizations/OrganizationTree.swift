import AppKit

final class OrganizationTree: SidebarOutline {
    private weak var sidebar: OrganizationSidebar?
    private var pending: Position?
    private var lastOrigin: CGFloat = 0

    func install(in scroll: NSScrollView, sidebar: OrganizationSidebar) {
        self.sidebar = sidebar
        install(in: scroll, columnID: "organization", label: "내 조직과 멤버")
        dataSource = sidebar
        delegate = sidebar
    }

    override func activate(row: Int, by input: Activation) {
        if input == .doubleClick, let agent = node(at: row) as? OrganizationAgent,
           let branch = parent(forItem: agent) as? OrganizationBranch, let sidebar {
            sidebar.beginAgentEdit(.init(library: sidebar.panel?.explorerLibrary, group: branch.group,
                                         member: nil, agent: agent))
            return
        }
        if let draft = node(at: row) as? OrganizationDraft {
            if input == .enter { draft.editor.focus() }
            return
        }
        if let invitation = node(at: row) as? ReceivedInvitation {
            if input == .enter { window?.makeFirstResponder(invitation.join) }
            return
        }
        super.activate(row: row, by: input)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = event.type == .keyDown ? selectedRow : row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0, let item = item(atRow: row) else { return nil }
        if let branch = item as? OrganizationBranch { return sidebar?.menu(for: branch.group) }
        guard let branch = parent(forItem: item) as? OrganizationBranch else { return nil }
        if let pending = item as? PendingInvitation {
            return sidebar?.menu(for: branch.group, invitation: pending.invitation)
        }
        if let agent = item as? OrganizationAgent { return sidebar?.menu(for: branch.group, agent: agent) }
        guard let person = item as? OrganizationPerson else { return nil }
        return sidebar?.menu(for: branch.group, member: person.member)
    }

    func clear() {
        pending = nil
        reloadData()
        scroll(.zero)
    }

    override func scrollRowToVisible(_ row: Int) {
        super.scrollRowToVisible(row)
        // AppKit estimates offscreen heights and may leave part of the first row clipped.
        if row == 0 && visibleRect.minY > 0 { scroll(.zero) }
    }

    // A refresh temporarily removes all members. Keep only IDs while permissions are rechecked.
    private enum Position {
        case bottom
        case row(group: String, member: String?, index: Int, offset: CGFloat)
    }

    private func position() -> Position? {
        let visible = visibleRect
        guard visible.minY > 0, numberOfRows > 0 else { return nil }
        if visible.maxY >= rect(ofRow: numberOfRows - 1).maxY { return .bottom }
        let row = rows(in: visible).location
        guard row < numberOfRows, let item = item(atRow: row),
              let branch = (item as? OrganizationBranch) ?? (parent(forItem: item) as? OrganizationBranch)
        else { return nil }
        let user = (item as? OrganizationPerson)?.member.userID ?? (item as? OrganizationAgent)?.id
        let key = user ?? (item as? PendingInvitation)?.invitation.id
        return .row(group: branch.group.id, member: key, index: childIndex(forItem: item),
                    offset: visible.minY - rect(ofRow: row).minY)
    }

    func update(_ change: () -> Void) {
        defer {
            sidebar?.reanchorInvitation()
            sidebar?.reanchorAgentSettings()
        }
        if lastOrigin != visibleRect.minY { pending = nil }
        let anchor = pending ?? position()
        let editor = sidebar?.draft?.popover == nil ? sidebar?.draft?.editor : nil
        let field = editor as? InlineNameEditor
        let focused = editor?.subviews.compactMap { $0 as? NSTextField }.first { $0.currentEditor() != nil }
        let range = focused?.currentEditor()?.selectedRange
        field?.suppressBlur = true
        change()
        field?.suppressBlur = false
        if let focused, let range, focused.isEnabled, focused.currentEditor() == nil,
           let draft = sidebar?.draft, editor === draft.editor {
            let row = self.row(forItem: draft)
            if row >= 0 {
                _ = view(atColumn: 0, row: row, makeIfNecessary: true)
                if window?.makeFirstResponder(focused) == true,
                   let input = focused.currentEditor(), NSMaxRange(range) <= input.string.utf16.count {
                    input.selectedRange = range
                }
            }
        }
        guard let anchor, let sidebar, numberOfRows > 0 else { return }
        pending = sidebar.branches.contains { $0.reading != nil } ? anchor : nil
        switch anchor {
        case .bottom:
            scrollRowToVisible(numberOfRows - 1)
        case let .row(group, user, index, offset):
            guard let branch = sidebar.branches.first(where: { $0.group.id == group }) else {
                pending = nil
                return
            }
            var row = row(forItem: branch)
            if let user, isItemExpanded(branch), !branch.people.isEmpty {
                let invite = branch.pending.firstIndex { $0.invitation.id == user }
                let person = branch.people.firstIndex { $0.member.userID == user }.map { $0 + branch.pending.count }
                let agent = branch.agents.firstIndex { $0.id == user }.map {
                    $0 + branch.pending.count + branch.people.count
                }
                let found = invite ?? person ?? agent ?? min(index, branch.childCount - 1)
                row = self.row(forItem: branch.child(found))
            }
            if row >= 0 { scroll(NSPoint(x: 0, y: rect(ofRow: row).minY + offset)) }
        }
        lastOrigin = visibleRect.minY
    }
}
