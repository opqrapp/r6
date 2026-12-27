import Foundation

@MainActor
func inviteAndJoin(_ owner: AccountAPI, _ member: AccountAPI, group: String) async throws -> [OrganizationMember] {
    let profile = try await member.me()
    let invitation = try await owner.inviteOrganizationMember("  \(profile.email.uppercased()) ", to: group)
    guard let incoming = try await member.incomingInvitations().first(where: { $0.id == invitation.id }),
          incoming.organizationID == group,
          !profile.organizations.contains(where: { $0.id == group && $0.role == "member" }) else {
        throw WorkspaceIssue("참여 전에 초대를 찾을 수 없거나 멤버십이 생겼습니다.")
    }
    try await member.acceptInvitation(incoming)
    return try await owner.organizationMembers(group)
}

@MainActor
func checkInvitations(owner: AccountAPI, member: AccountAPI, group: String) async throws {
    let unknown = try await owner.inviteOrganizationMember("unknown@example.invalid", message: " \r\n ", to: group)
    let retry = try await owner.inviteOrganizationMember(unknown.email.uppercased(), to: group)
    guard unknown == retry, unknown.message == nil, unknown.mailStatus == "disabled",
          try await owner.organizationMembers(group).count == 1,
          try await owner.organizationInvitations(group) == [unknown],
          try await member.incomingInvitations().isEmpty else {
        throw WorkspaceIssue("미가입 초대가 중복되었거나 다른 계정에 노출됐습니다.")
    }
    try await owner.cancelInvitation(unknown)
    let text = String(repeating: "한💬", count: 119) + "\n끝"
    let message = " " + text.replacingOccurrences(of: "\n", with: "\r\n") + " "
    let sent = try await owner.inviteOrganizationMember(member.me().email, message: message, to: group)
    guard let received = try await member.incomingInvitations().first,
          received.id == sent.id, received.message == text else { throw SyncFailure.invalid }
    try await member.declineInvitation(sent)
    guard try await owner.organizationInvitations(group).isEmpty,
          try await member.incomingInvitations().isEmpty,
          try await owner.organizationMembers(group).count == 1 else {
        throw WorkspaceIssue("거절한 초대가 남았거나 멤버 권한이 생겼습니다.")
    }
}

func checkServerInvitationLinks() {
    let links: [(SyncServer?, String)] = [
        (.prod, "r6://invitations"), (.beta, "r6://beta/invitations"), (nil, DocumentLink.scheme + "://invitations")
    ]
    for (server, raw) in links {
        let link = InvitationLink(server: server)
        let channel: AppChannel = server == nil ? .dev : .prod
        let url = URL(string: raw)!
        precondition(link.string == raw && InvitationLink(url, channel: channel) == link)
        precondition(InvitationLink(url, channel: server == nil ? .prod : .dev) == nil)
        precondition(DocumentLink(url, channel: channel) == nil)
        for invalid in [raw + "/accept", raw + "?email=other", raw + "#fragment", "wrong-" + raw] {
            precondition(InvitationLink(URL(string: invalid)!, channel: channel) == nil)
        }
    }
    for raw in ["r6-beta://invitations", "r6://beta:443/invitations", "r6://open/invitations"] {
        precondition(InvitationLink(URL(string: raw)!, channel: .prod) == nil)
    }
    print("운영·베타·개발 초대함 링크 구분과 계정·참여 지시 차단 통과")
}
