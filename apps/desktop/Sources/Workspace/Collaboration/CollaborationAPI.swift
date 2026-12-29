import Foundation

struct ShareMember: Decodable, Equatable, Sendable {
    let userID: String
    let email: String
    let role: CollaborationRole
    var inherited: Bool?

    var readOnly: Bool { role == .owner || inherited == true }
}

struct ShareScope: Equatable, Sendable {
    let workspace: String
    let document: String?

    var membersPath: String {
        get throws {
            guard UUID(uuidString: workspace)?.uuidString == workspace else { throw AccountError.invalid }
            let root = "workspaces/" + workspace
            guard let document else { return root + "/collaborators" }
            guard UUID(uuidString: document)?.uuidString == document else { throw AccountError.invalid }
            return root + "/documents/" + document + "/collaborators"
        }
    }
}

struct PresencePage: Decodable, Sendable {
    let participants: [PresencePeer]
    let viewers: [DocumentViewer]?
    let role: CollaborationRole
    let inherited: Bool?
    let seq: Int64
    let supportsAnchors: Bool?
}

extension AccountAPI {
    private struct MemberList: Decodable {
        let members: [ShareMember]
    }

    private func checkedMembers(_ data: Data) throws -> [ShareMember] {
        let members = try AccountHTTP.decode(MemberList.self, from: data).members
        guard members.count <= 4096,
              Set(members.map(\.userID)).count == members.count,
              members.allSatisfy({ Self.validMember(userID: $0.userID, email: $0.email) }) else {
            throw AccountError.invalid
        }
        return members
    }

    func members(in scope: ShareScope) async throws -> [ShareMember] {
        try await checkedMembers(send("GET", path: scope.membersPath))
    }

    func share(_ scope: ShareScope, with email: String, as role: CollaborationRole,
               existing userID: String? = nil) async throws -> [ShareMember] {
        guard role != .owner else { throw AccountError.invalid }
        let address = try Self.invitationEmail(email)
        var request = ["email": address, "role": role.rawValue]
        if let userID {
            guard UUID(uuidString: userID)?.uuidString == userID else { throw AccountError.invalid }
            request["userID"] = userID
        }
        let data = try JSONEncoder().encode(request)
        do {
            return try await checkedMembers(send("PUT", path: scope.membersPath, body: data))
        } catch AccountError.notFound {
            throw WorkspaceIssue("공유 대상을 찾을 수 없습니다. 상대방이 같은 서버에 Google 계정으로 로그인했는지 확인하세요.")
        } catch AccountError.rejected(409) {
            throw WorkspaceIssue("이미 상위 권한이 있거나 변경할 수 없는 계정입니다. 공유 범위와 계정을 확인하세요.")
        } catch AccountError.workspaceLimit {
            throw WorkspaceIssue("워크스페이스의 공유 수 또는 상대방이 공유받은 항목 수가 한도에 도달했습니다.")
        }
    }

    func remove(_ member: ShareMember, from scope: ShareScope) async throws -> [ShareMember] {
        guard UUID(uuidString: member.userID)?.uuidString == member.userID,
              !member.readOnly else { throw AccountError.invalid }
        return try await checkedMembers(send("DELETE", path: scope.membersPath + "/" + member.userID))
    }

    func leaveShare(_ workspace: String) async throws {
        guard UUID(uuidString: userID)?.uuidString == userID else { throw AccountError.invalid }
        // A one-document guest's workspace is the alias for that specific grant.
        let access = ShareScope(workspace: workspace, document: nil)
        _ = try await send("DELETE", path: access.membersPath + "/" + userID)
    }

    func presence(_ location: PresenceLocation, in workspace: String,
                  view: DocumentViewRequest? = nil) async throws -> PresencePage {
        guard location.valid, UUID(uuidString: workspace)?.uuidString == workspace else { throw AccountError.invalid }
        let body = try JSONEncoder().encode(location)
        let result = try await send("POST", path: "workspaces/" + workspace + "/presence", body: body, view: view)
        let page = try AccountHTTP.decode(PresencePage.self, from: result)
        guard page.seq >= 0, page.inherited != true || page.role == .editor, page.participants.count <= 128,
              Set(page.participants.map(\.clientID)).count == page.participants.count,
              page.participants.allSatisfy({
                  $0.location.documentID == location.documentID && $0.clientID != location.clientID
              }) else { throw AccountError.invalid }
        if let viewers = page.viewers {
            guard view != nil, page.role != .viewer, viewers.count <= DocumentViewer.limit,
                  Set(viewers.map(\.userID)).count == viewers.count,
                  viewers.allSatisfy({
                      $0.userID != userID && Self.validMember(userID: $0.userID, email: $0.email)
                          && (1...253_402_300_799).contains($0.openedAt)
                  }) else { throw AccountError.invalid }
        }
        return page
    }

    func leave(clientID: String, workspace: String) async throws {
        guard UUID(uuidString: workspace)?.uuidString == workspace,
              UUID(uuidString: clientID)?.uuidString == clientID else { throw AccountError.invalid }
        _ = try await send("DELETE", path: "workspaces/" + workspace + "/presence/" + clientID)
    }
}
