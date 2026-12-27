import AppKit

extension WorkspaceApplication {
    // Writes share the explorer's operation queue and session cancellation.
    func manageOrganization(_ change: OrganizationChange, from owner: WorkspaceWindow,
                            library: WorkspaceLibrary) async throws {
        try requireCurrent(library)
        let sidebar = owner.panel.organizations
        guard owner.panel.explorerLibrary === library, !library.offline else {
            throw WorkspaceIssue("인터넷에 연결한 뒤 조직 목록을 새로 고쳐 주세요.")
        }
        func check(_ group: AccountOrganization, role: String) throws {
            guard group.role == role, group.id != library.profile.personalOrganizationID,
                  library.profile.organizations.contains(group) else {
                throw WorkspaceIssue("조직에 대한 권한을 확인할 수 없습니다. 목록을 새로 고쳐 주세요.")
            }
        }
        sidebar.setSaving(true)
        defer { sidebar.setSaving(false) }
        do {
            let api = library.api
            switch change {
            case .create(let name):
                let group = try await api.createOrganization(name: name)
                try requireCurrent(library)
                try await library.recordMembership(group, joined: true)
            case .invite(let email, let message, let group):
                try check(group, role: "admin")
                let sent = try await api.inviteOrganizationMember(email, message: message, to: group.id)
                try showInvitation(sent, replacing: nil, in: group, library: library)
            case .resend(let invitation, let group):
                try check(group, role: "admin")
                guard invitation.organizationID == group.id else { throw AccountError.invalid }
                let sent = try await api.resendInvitation(invitation)
                try showInvitation(sent, replacing: invitation, in: group, library: library)
            case .cancel(let invitation, let group):
                try check(group, role: "admin")
                guard invitation.organizationID == group.id else { throw AccountError.invalid }
                try await api.cancelInvitation(invitation)
                try showInvitation(nil, replacing: invitation, in: group, library: library)
            case .accept(let invitation):
                guard library.invitations.contains(invitation) else { throw AccountError.invalid }
                try await acceptOrganizationInvitation(invitation, from: owner, library: library)
            case .decline(let invitation):
                guard library.invitations.contains(invitation) else { throw AccountError.invalid }
                try await api.declineInvitation(invitation)
                try requireCurrent(library)
                library.invitations.removeAll { $0.id == invitation.id }
            case .remove(let member, let group):
                try check(group, role: "admin")
                guard member.role == "member" else { throw AccountError.invalid }
                let members = try await api.removeOrganizationMember(member.userID, from: group.id)
                try showRoster(members, group: group, library: library)
            case .agent(let action, let group):
                try check(group, role: "admin")
                let agents = try await api.changeAgent(action, in: group)
                try requireCurrent(library)
                for window in windows {
                    let view = window.panel.organizations
                    let members = view.members(in: group)
                    if members.isEmpty {
                        view.reloadMembers(of: group, library: library)
                    } else {
                        view.show(members, in: group.id, library: library, agents: .success(agents))
                    }
                }
            case .leave(let group):
                try check(group, role: "member")
                try await leaveOrganization(group, library: library)
            case .delete(let group):
                try check(group, role: "admin")
                try await api.deleteOrganization(group.id)
                try requireCurrent(library)
                try await library.recordMembership(group, joined: false)
            }
        } catch {
            try requireCurrent(library)
            // Another session may have already added or removed this person.
            switch change {
            case .invite(_, _, let group), .resend(_, let group), .cancel(_, let group),
                 .remove(_, let group), .leave(let group), .delete(let group), .agent(_, let group):
                for window in windows {
                    window.panel.organizations.reloadMembers(of: group, library: library)
                }
            case .create, .accept, .decline: break
            }
            refreshExplorer(library)
            throw error
        }
    }

    private func showInvitation(_ next: OrganizationInvitation?, replacing old: OrganizationInvitation?,
                                in group: AccountOrganization, library: WorkspaceLibrary) throws {
        try requireCurrent(library)
        for owner in windows {
            owner.panel.organizations.updateInvitation(next, replacing: old, in: group, library: library)
        }
    }

    private func showRoster(_ members: [OrganizationMember], group: AccountOrganization,
                            library: WorkspaceLibrary) throws {
        try requireCurrent(library)
        for owner in windows {
            owner.panel.organizations.show(members, in: group.id, library: library)
        }
    }

    private func leaveOrganization(_ group: AccountOrganization, library: WorkspaceLibrary) async throws {
        let targets = windows.filter { $0.panel.activeOrganizationID == group.id }
        for target in targets {
            guard !target.importing, target.window?.attachedSheet == nil else {
                throw WorkspaceIssue("가져오기나 편집 작업을 마친 뒤 다시 시도하세요.")
            }
            try target.saveAll()
        }
        // A waiting pull can return 404 before DELETE returns and cancel the last window's operation.
        for target in targets { target.syncUI.stop() }
        do {
            try await library.api.leaveOrganization(group.id)
        } catch {
            try requireCurrent(library)
            for target in targets where windows.contains(where: { $0 === target }) {
                try authorize(target, library: library)
            }
            throw error
        }
        try requireCurrent(library)
        try await library.recordMembership(group, joined: false)
    }
}
