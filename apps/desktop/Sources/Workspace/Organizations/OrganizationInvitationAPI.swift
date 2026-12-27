import Foundation

struct OrganizationInvitation: Decodable, Equatable, Sendable {
    let id: String
    let organizationID: String
    let organizationName: String
    let email: String
    let inviterEmail: String
    let message: String?
    let mailStatus: String
    let expiresAt: Int64
    let replacesShares: Bool

    fileprivate func validate(in group: String? = nil) throws {
        guard UUID(uuidString: id)?.uuidString == id,
              UUID(uuidString: organizationID)?.uuidString == organizationID,
              group == nil || group == organizationID,
              WorkspaceLibrary.isValidName(organizationName),
              (try? AccountAPI.invitationEmail(email)) == email,
              (1...512).contains(inviterEmail.utf8.count),
              inviterEmail.rangeOfCharacter(from: .controlCharacters) == nil,
              (try? AccountAPI.invitationMessage(message ?? "")) == (message ?? ""),
              ["sending", "sent", "failed", "disabled"].contains(mailStatus),
              expiresAt > 0 else { throw AccountError.invalid }
    }
}

extension AccountAPI {
    static func invitationMessage(_ value: String) throws -> String {
        let normalized = value.replacingOccurrences(of: "\r\n", with: "\n")
        guard !normalized.unicodeScalars.contains(where: {
            $0 != "\n" && $0.properties.generalCategory == .control
        }) else { throw WorkspaceIssue("초대 메시지에 줄바꿈 외의 제어 문자를 넣을 수 없습니다.") }
        let text = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.unicodeScalars.count <= 240 else { throw WorkspaceIssue("초대 메시지는 240자까지 입력할 수 있습니다.") }
        return text
    }

    func incomingInvitations() async throws -> [OrganizationInvitation] {
        try await invitations(in: nil)
    }

    func organizationInvitations(_ organizationID: String) async throws -> [OrganizationInvitation] {
        try await invitations(in: organizationID)
    }

    private func invitations(in group: String?) async throws -> [OrganizationInvitation] {
        struct List: Decodable { let invitations: [OrganizationInvitation] }
        let path = try group.map { try organizationPath($0) + "/invitations" } ?? "invitations"
        let data: Data
        do {
            data = try await send("GET", path: path)
        } catch AccountError.notFound {
            // Earlier servers have no invitation endpoints.
            return []
        }
        let list = try AccountHTTP.decode(List.self, from: data).invitations
        guard list.count <= 128, Set(list.map(\.id)).count == list.count else { throw AccountError.invalid }
        for invitation in list { try invitation.validate(in: group) }
        return list
    }

    func inviteOrganizationMember(_ email: String, message: String = "",
                                  to organizationID: String) async throws -> OrganizationInvitation {
        let address = try Self.invitationEmail(email)
        let text = try Self.invitationMessage(message)
        let path = try organizationPath(organizationID) + "/invitations"
        var fields = ["email": address]
        if !text.isEmpty { fields["message"] = text }
        let body = try JSONEncoder().encode(fields)
        let data = try await invitationRequest("POST", path: path, body: body)
        let sent = try checkedInvitation(data, in: organizationID, email: address)
        if (sent.message ?? "") != text {
            throw WorkspaceIssue("이미 보낸 초대가 있습니다. 새 메시지는 전송되지 않았습니다.")
        }
        return sent
    }

    func resendInvitation(_ invitation: OrganizationInvitation) async throws -> OrganizationInvitation {
        let path = try sentInvitationPath(invitation) + "/resend"
        let data = try await invitationRequest("POST", path: path)
        return try checkedInvitation(data, in: invitation.organizationID, email: invitation.email)
    }

    func cancelInvitation(_ invitation: OrganizationInvitation) async throws {
        _ = try await invitationRequest("DELETE", path: sentInvitationPath(invitation))
    }

    func acceptInvitation(_ invitation: OrganizationInvitation) async throws {
        try invitation.validate()
        let body = try JSONEncoder().encode(["replaceShares": invitation.replacesShares])
        _ = try await invitationRequest("POST", path: "invitations/\(invitation.id)/accept", body: body)
    }

    func declineInvitation(_ invitation: OrganizationInvitation) async throws {
        try invitation.validate()
        _ = try await invitationRequest("DELETE", path: "invitations/\(invitation.id)")
    }

    private func sentInvitationPath(_ invitation: OrganizationInvitation) throws -> String {
        try invitation.validate()
        return try organizationPath(invitation.organizationID) + "/invitations/" + invitation.id
    }

    private func checkedInvitation(_ data: Data, in group: String, email: String) throws -> OrganizationInvitation {
        let invitation = try AccountHTTP.decode(OrganizationInvitation.self, from: data)
        try invitation.validate(in: group)
        guard invitation.email.caseInsensitiveCompare(email) == .orderedSame else { throw AccountError.invalid }
        return invitation
    }

    private func invitationRequest(_ method: String, path: String, body: Data? = nil) async throws -> Data {
        do {
            return try await send(method, path: path, body: body)
        } catch AccountError.notFound where path.hasSuffix("/invitations") {
            throw WorkspaceIssue("이 조직에서 초대할 수 없습니다. 조직과 서버 버전을 확인하세요.")
        } catch AccountError.notFound {
            throw WorkspaceIssue("초대가 만료되었거나 취소되었습니다. 초대받은 계정인지 확인하세요.")
        } catch AccountError.rejected(400) {
            throw WorkspaceIssue("이메일 주소를 확인하세요.")
        } catch AccountError.rejected(403) {
            throw WorkspaceIssue("이 계정으로는 초대를 처리할 수 없습니다.")
        } catch AccountError.rejected(409) where path.hasSuffix("/invitations") {
            throw WorkspaceIssue("이미 조직에 참여했거나 이메일을 확인할 수 없습니다.")
        } catch AccountError.rejected(409) {
            throw WorkspaceIssue("초대나 공유 권한이 바뀌었습니다. 새로 고친 뒤 다시 확인하세요.")
        } catch AccountError.workspaceLimit {
            throw WorkspaceIssue("조직, 멤버 또는 대기 중인 초대 수가 한도에 도달했습니다.")
        }
    }
}
