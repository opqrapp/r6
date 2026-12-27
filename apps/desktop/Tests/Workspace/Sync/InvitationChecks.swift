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
    let link = DocumentLink.scheme + "://invitations"
    guard let inbox = URL(string: link), InvitationFocus.matches(inbox), DocumentLink(inbox) == nil else {
        throw SyncFailure.invalid
    }
    for raw in [link + "/accept", link + "?email=other", "wrong-" + link] {
        guard let url = URL(string: raw), !InvitationFocus.matches(url) else { throw SyncFailure.invalid }
    }
}
