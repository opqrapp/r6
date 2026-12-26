import AppKit

enum TeamAction {
    case create, join
    case invite(AccountOrganization), remove(AccountOrganization)
}

extension AccountProfile {
    func title(for organization: AccountOrganization) -> String {
        guard organization.id != personalOrganizationID else { return organization.name }
        let duplicate = organizations.contains { $0.id != organization.id && $0.name == organization.name }
        let suffix = duplicate ? " · " + organization.id.prefix(8) : ""
        return "공동 · " + organization.name + suffix
    }
}

extension NavigationSidebar {
    func addTeamActions(_ library: WorkspaceLibrary) {
        guard WorktreeProfile.current?.isSync != false, let menu = organizationPicker.menu else { return }
        organizationPicker.autoenablesItems = false
        func add(_ title: String, _ symbol: String, _ action: TeamAction) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = action
            item.isEnabled = !library.offline
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        if let team = library.profile.organizations.first(where: { $0.id == organizationID }),
           team.id != library.profile.personalOrganizationID, team.canManageMembers == true {
            add("멤버 초대…", "person.badge.plus", .invite(team))
            add("멤버 제외…", "person.badge.minus", .remove(team))
            menu.addItem(.separator())
        }
        add("공동 조직 만들기…", "person.2.badge.plus", .create)
        add("초대 코드로 참여…", "ticket", .join)
    }
}

extension WorkspaceApplication {
    func performTeamAction(_ action: TeamAction, from owner: WorkspaceWindow, library: WorkspaceLibrary) async throws {
        guard WorktreeProfile.current?.isSync != false, !library.offline else {
            throw WorkspaceIssue("동기화 서버에 연결한 뒤 다시 시도하세요.")
        }
        func checkWindow() throws {
            try requireCurrent(library)
            guard windows.contains(where: { $0 === owner }), owner.window?.isExcludedFromWindowsMenu == false else {
                throw CancellationError()
            }
        }
        try checkWindow()
        switch action {
        case .create:
            guard let name = TeamDialog.name() else { return }
            try checkWindow()
            let group = try await library.api.createOrganization(name: name)
            try await library.refresh()
            try checkWindow()
            guard library.profile.organizations.contains(where: { $0.id == group.id && $0.canManageMembers == true })
            else { throw AccountError.invalid }
            owner.panel.organizationID = group.id
            let opened = try await library.create(name: "공동 작업", organizationID: group.id)
            try replace(owner, with: opened, entry: nil, library: library)
            refreshExplorer(library)
        case .join:
            guard let code = TeamDialog.code() else { return }
            try checkWindow()
            let preview = try await library.api.previewOrganization(code: code)
            try checkWindow()
            guard TeamDialog.confirmJoin(preview) else { return }
            try checkWindow()
            let group = try await library.api.joinOrganization(code: code)
            guard group.id == preview.id, group.name == preview.name else { throw AccountError.invalid }
            try await library.refresh()
            try checkWindow()
            guard library.profile.organizations.contains(where: { $0.id == group.id }) else { throw AccountError.invalid }
            owner.panel.organizationID = group.id
            owner.sidebarItem?.isCollapsed = false
            owner.panel.endSearch()
            if let first = library.choices.first(where: { $0.organizationID == group.id && $0.remote?.published == true }) {
                let opened = try await library.openChoice(first)
                try replace(owner, with: opened, entry: nil, library: library)
            }
        case .invite(let group):
            guard mayManage(group, in: library), TeamDialog.confirmInvite(group) else { return }
            try checkWindow()
            let invite = try await library.api.invite(organizationID: group.id)
            try checkWindow()
            TeamDialog.present(invite, for: group)
        case .remove(let group):
            guard mayManage(group, in: library) else { return }
            let members = try await library.api.organizationMembers(organizationID: group.id)
            try checkWindow()
            let others = members.filter { $0.userID != library.api.userID }
            guard let member = TeamDialog.remove(from: group, members: others) else { return }
            try checkWindow()
            try await library.api.removeMember(userID: member.userID, organizationID: group.id)
            try checkWindow()
            for window in windows where window.panel.activeOrganizationID == group.id {
                window.syncUI.comments.refreshMembers()
            }
        }
    }

    private func mayManage(_ group: AccountOrganization, in library: WorkspaceLibrary) -> Bool {
        group.id != library.profile.personalOrganizationID && group.canManageMembers == true &&
            library.profile.organizations.contains(group)
    }
}
