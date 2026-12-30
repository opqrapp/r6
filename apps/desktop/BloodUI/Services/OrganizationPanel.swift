import Foundation

@MainActor
final class OrganizationPanel {
    enum Action {
        case create
        case incoming(OrganizationInvitation)
        case outgoing(AccountOrganization, OrganizationInvitation)
        case invite(AccountOrganization, String, String)
        case remove(AccountOrganization, OrganizationMember)
        case exit(AccountOrganization)
        case agent(AccountOrganization, AgentDraft)

        var group: AccountOrganization? {
            switch self {
            case .create, .incoming: nil
            case .invite(let g, _, _), .remove(let g, _), .outgoing(let g, _), .exit(let g), .agent(let g, _): g
            }
        }
    }

    let document: UInt64
    var actions = [UInt64: Action]()
    init(document: UInt64) { self.document = document }

    func check(_ service: DesktopService, library: WorkspaceLibrary) throws {
        try Task.checkCancellation()
        guard service.organizationPanel === self, service.library === library,
              service.api == library.api, !library.offline else { throw AccountError.authentication }
        if document != 0 {
            guard try service.entry(document).kind == .document else { throw AccountError.notFound }
        }
    }

    func only(_ action: Action, id: UInt64) -> UInt64 {
        actions = [id: action]
        return id
    }

    func finished(_ title: String, name: String) -> [DesktopRow] {
        actions.removeAll()
        return [DesktopRow(title, name), DesktopRow("조직 목록으로", op: 146)]
    }
}

extension DesktopService {
    func organizations(_ request: DesktopRequest, document: UInt64, library: WorkspaceLibrary) async throws -> PanelResult {
        guard request.panel == 4, !library.offline else { throw AccountError.authentication }
        if request.command == 0 {
            let panel = OrganizationPanel(document: document)
            organizationPanel = panel
            let rows = try await directory(panel, library: library)
            try panel.check(self, library: library)
            return PanelResult(rows: rows)
        }
        guard let panel = organizationPanel, panel.document == document,
              let action = panel.actions[request.target] else { throw AccountError.notFound }
        try panel.check(self, library: library)
        if case .create = action, request.command == 154 {
            let created = try await library.api.createOrganization(name: request.text)
            try panel.check(self, library: library)
            // The organization already exists even if registering its workspace fails.
            panel.actions.removeAll()
            changed = true
            do {
                try await library.recordMembership(created, joined: true)
                try panel.check(self, library: library)
                let next = try await library.create(name: "회사 작업공간", organizationID: created.id,
                                                    initialWorkNote: true)
                try panel.check(self, library: library)
                try activate(next, in: library)
                return PanelResult(rows: [], switched: true)
            } catch {
                try panel.check(self, library: library)
                let title = "‘\(created.name)’ 조직을 만들었지만 회사 작업공간을 열지 못했습니다."
                return PanelResult(rows: [DesktopRow(title, error.localizedDescription),
                                          DesktopRow("조직 목록으로", op: 146)])
            }
        }
        if let group = action.group {
            let profile = try await library.api.me()
            try panel.check(self, library: library)
            let role = request.command == 205 ? "member" : "admin"
            guard group.id != profile.personalOrganizationID, profile.organizations.contains(group),
                  group.role == role else { throw AccountError.rejected(403) }
        }
        let rows = try await organizationAction(action, request, panel: panel, library: library)
        try panel.check(self, library: library)
        return PanelResult(rows: rows)
    }

    private func directory(_ panel: OrganizationPanel, library: WorkspaceLibrary) async throws -> [DesktopRow] {
        let api = library.api
        let profile = try await api.me()
        func key(_ action: OrganizationPanel.Action) -> UInt64 {
            let id = issueID()
            panel.actions[id] = action
            return id
        }
        var rows = [DesktopRow(profile.email, "내 계정"), DesktopRow("＋ 조직 만들기", op: 154, a: key(.create))]
        let invitations = try await api.incomingInvitations()
        try panel.check(self, library: library)
        library.invitations = invitations
        for invitation in invitations {
            let id = key(.incoming(invitation))
            let name = invitation.organizationName
            rows.append(DesktopRow(name, "초대자 · " + invitation.inviterEmail))
            if let message = invitation.message { rows.append(DesktopRow("초대 메시지", message)) }
            if invitation.replacesShares {
                rows.append(DesktopRow("기존 개별 공유가 조직 권한으로 바뀝니다.", "탈퇴해도 복구되지 않습니다."))
            }
            rows.append(DesktopRow(name + " 참여…", "전체 문서 편집 및 기록 열람", op: 200, a: id))
            rows.append(DesktopRow(name + " 초대 거절…", "참여하려면 다시 초대받아야 합니다.", op: 201, a: id))
        }
        for group in profile.organizations {
            try panel.check(self, library: library)
            let admin = group.role == "admin"
            let name = profile.organizationTitle(group)
            let role = admin ? "관리자" : group.role == "member" ? "멤버" : "게스트"
            rows.append(DesktopRow(name, role))
            if group.id == profile.personalOrganizationID || group.role == "guest" { continue }
            let members = try await api.organizationMembers(group.id)
            for member in members {
                if admin && member.role == "member" && member.userID != api.userID {
                    let detail = name + " 접근 권한 제거 · 기기에 사본이 남을 수 있습니다."
                    rows.append(DesktopRow(member.email + " 내보내기…", detail, op: 204, a: key(.remove(group, member))))
                } else {
                    rows.append(DesktopRow(member.email, member.role == "admin" ? "관리자" : "멤버"))
                }
            }
            if admin {
                rows.append(DesktopRow("멤버 초대…", name, op: 156, a: key(.invite(group, "", ""))))
                for invite in try await api.organizationInvitations(group.id) {
                    let id = key(.outgoing(group, invite))
                    rows.append(DesktopRow(invite.email + " 재전송…", name + " · " + invite.mailStatus, op: 202, a: id))
                    rows.append(DesktopRow(invite.email + " 초대 취소…", name + " 참여 불가", op: 203, a: id))
                }
            }
            do {
                let agents = try await api.organizationAgents(group)
                for agent in agents {
                    if admin {
                        rows.append(DesktopRow(agent.name + " 설정…", agent.model ?? "", op: 210,
                                               a: key(.agent(group, AgentDraft(agent)))))
                    } else { rows.append(DesktopRow(agent.name, "에이전트")) }
                }
                if admin {
                    rows.append(DesktopRow("＋ 에이전트 추가", name, op: 210, a: key(.agent(group, AgentDraft(nil)))))
                }
            } catch {
                try panel.check(self, library: library)
                rows.append(DesktopRow("에이전트를 읽지 못했습니다.", error.localizedDescription))
            }
            if admin {
                let detail = "모든 멤버 제외 · 조직과 휴지통 자료 복원 불가"
                rows.append(DesktopRow(name + " 삭제…", detail, op: 206, a: key(.exit(group))))
            } else {
                let detail = "접근 권한이 사라지고 미전송 편집은 이 Mac에 남습니다."
                rows.append(DesktopRow(name + " 나가기…", detail, op: 205, a: key(.exit(group))))
            }
        }
        return rows
    }

    private func organizationAction(_ action: OrganizationPanel.Action, _ request: DesktopRequest,
                                    panel: OrganizationPanel, library: WorkspaceLibrary) async throws -> [DesktopRow] {
        let api = library.api
        let text = request.text
        let op = request.command
        func confirm(_ expected: String) throws {
            guard text == expected else { throw WorkspaceIssue("확인 문구를 다시 입력하세요.") }
        }
        switch action {
        case .incoming(let invite) where op == 200 || op == 201:
            try confirm(op == 200 ? "참여" : "거절")
            guard try await api.incomingInvitations().contains(invite) else { throw AccountError.notFound }
            try panel.check(self, library: library)
            if op == 200 {
                if invite.replacesShares && opened?.binding.account?.organizationID == invite.organizationID {
                    throw WorkspaceIssue("공유 문서를 동기화하고 개인 공간으로 전환한 뒤 참여하세요.")
                }
                try await api.acceptInvitation(invite)
                try panel.check(self, library: library)
                try await library.refreshForAccessCheck()
            } else { try await api.declineInvitation(invite) }
            library.invitations.removeAll { $0.id == invite.id }
            return panel.finished(op == 200 ? "참여했습니다." : "초대를 거절했습니다.", name: invite.organizationName)
        case .outgoing(let group, let invitation) where op == 202 || op == 203:
            try confirm(op == 202 ? "재전송" : "취소")
            guard try await api.organizationInvitations(group.id).contains(invitation) else { throw AccountError.notFound }
            try panel.check(self, library: library)
            if op == 202 { _ = try await api.resendInvitation(invitation) }
            else { try await api.cancelInvitation(invitation) }
            return panel.finished(op == 202 ? "초대를 다시 보냈습니다." : "초대를 취소했습니다.", name: invitation.email)
        case .invite(let group, let email, let message):
            if op == 208 {
                try confirm("초대")
                guard !email.isEmpty else { throw AccountError.invalid }
                let invite = try await api.inviteOrganizationMember(email, message: message, to: group.id)
                return panel.finished("참여 초대를 만들었습니다.", name: invite.email + " · " + invite.mailStatus)
            }
            guard op == 156 || op == 207 else { throw AccountError.invalid }
            let address = try op == 156 ? AccountAPI.invitationEmail(text) : email
            let note = try op == 207 ? AccountAPI.invitationMessage(text) : message
            let id = panel.only(.invite(group, address, note), id: issueID())
            return [DesktopRow(group.name, "참여하면 모든 문서를 편집하고 이전 기록을 볼 수 있습니다."),
                    DesktopRow(address, "초대할 이메일 수정…", op: 156, a: id),
                    DesktopRow("초대 메시지…", note, op: 207, a: id),
                    DesktopRow("초대 보내기…", address, op: 208, a: id), DesktopRow("취소", op: 146)]
        case .remove(let group, let member) where op == 204:
            try confirm(member.email)
            guard member.role == "member", member.userID != api.userID,
                  try await api.organizationMembers(group.id).contains(member) else { throw AccountError.notFound }
            try panel.check(self, library: library)
            _ = try await api.removeOrganizationMember(member.userID, from: group.id)
            return panel.finished("멤버를 내보냈습니다.", name: member.email)
        case .exit(let group) where op == 205 || op == 206:
            try confirm(group.name)
            guard opened?.binding.account?.organizationID != group.id else {
                throw WorkspaceIssue("개인 공간으로 전환하고 다시 시도하세요.")
            }
            if op == 206 {
                try await library.refreshForAccessCheck()
                try panel.check(self, library: library)
                guard library.profile.organizations.contains(group),
                      !library.choices.contains(where: { $0.organizationID == group.id }) else {
                    throw WorkspaceIssue("등록과 동기화를 마치고 조직의 워크스페이스를 모두 휴지통으로 옮겨 주세요.")
                }
                try await api.deleteOrganization(group.id)
            } else { try await api.leaveOrganization(group.id) }
            try panel.check(self, library: library)
            try await library.recordMembership(group, joined: false)
            return panel.finished(op == 206 ? "조직을 삭제했습니다." : "조직에서 나왔습니다.", name: group.name)
        case .agent(let group, let draft):
            return try await agentAction(request, draft: draft, group: group, panel: panel, library: library)
        default: throw AccountError.invalid
        }
    }
}
