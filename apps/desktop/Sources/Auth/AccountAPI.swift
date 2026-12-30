import Foundation

struct AccountOrganization: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let role: String
}

struct AccountProfile: Codable, Equatable, Sendable {
    let userID: String
    let email: String
    let personalOrganizationID: String
    let organizations: [AccountOrganization]

    func validate(userID: String) throws {
        let ids = Set(organizations.map(\.id))
        guard self.userID == userID, UUID(uuidString: userID) != nil,
              personalOrganizationID.isEmpty || organizations.contains(where: {
                  $0.id == personalOrganizationID && $0.role == "admin"
              }), ids.count == organizations.count,
              organizations.allSatisfy({
                  UUID(uuidString: $0.id) != nil && !$0.name.isEmpty && ["admin", "member", "guest"].contains($0.role)
              })
        else { throw AccountError.invalid }
    }
}

struct AccountWorkspace: Decodable, Equatable, Sendable {
    let id: String
    let organizationID: String
    let name: String
    let published: Bool
    let canMigrateLocalV2: Bool
    // Servers predating workspace management allow reading and registration only.
    var revision: Int64?
    var deleted: Bool?
    var isDefault: Bool?
    var canManage: Bool?
    var role: CollaborationRole?
    var inherited: Bool?
    var documentID: String?
    var documentKey: String?
    var starterCompanyID: String?

    func validate(organizationID: String?, inTrash: Bool = false) throws {
        guard UUID(uuidString: id)?.uuidString == id, UUID(uuidString: self.organizationID) != nil,
              organizationID == nil || self.organizationID == organizationID,
              (deleted ?? false) == inTrash, (revision ?? 0) >= 0,
              documentID.map({ UUID(uuidString: $0)?.uuidString == $0 && role != nil && role != .owner }) ?? true,
              role == nil || role == .owner || canManage != true,
              inherited != true || (role == .editor && documentID == nil),
              !name.isEmpty else { throw AccountError.invalid }
    }
}

struct AccountAPI: Sendable, Equatable {
    let server: String
    let userID: String
    let sessionToken: String
    let googleProfile: GoogleProfile?
    var onProfile: (@MainActor @Sendable (AccountAPI, AccountProfile) async throws -> Void)?
    var onUnauthorized: (@MainActor @Sendable (AccountAPI) -> Void)?

    init(server: String, userID: String, sessionToken: String, googleProfile: GoogleProfile? = nil) {
        self.server = server
        self.userID = userID
        self.sessionToken = sessionToken
        self.googleProfile = googleProfile
    }

    static func == (lhs: AccountAPI, rhs: AccountAPI) -> Bool {
        lhs.server == rhs.server && lhs.userID == rhs.userID && lhs.sessionToken == rhs.sessionToken
    }

    static func validMember(userID: String, email: String) -> Bool {
        UUID(uuidString: userID)?.uuidString == userID &&
            !email.isEmpty && email.utf8.count <= 512 &&
            email.rangeOfCharacter(from: .controlCharacters) == nil
    }

    static func invitationEmail(_ email: String) throws -> String {
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = address.split(separator: "@", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }),
              address.utf8.count <= 512, address.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              address.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw WorkspaceIssue("초대할 계정의 이메일 주소를 확인하세요.")
        }
        return address
    }

    func send(_ method: String, path: String, query: [URLQueryItem] = [],
              body: Data? = nil, view: DocumentViewRequest? = nil) async throws -> Data {
        do {
            return try await AccountHTTP.send(method, server: server, path: path, token: sessionToken,
                                              query: query, body: body, view: view)
        } catch AccountError.authentication {
            await onUnauthorized?(self)
            throw AccountError.authentication
        }
    }

    func me() async throws -> AccountProfile {
        let query = [URLQueryItem(name: "sharing", value: "1")]
        let profile = try await AccountHTTP.decode(AccountProfile.self, from: send("GET", path: "me", query: query))
        try profile.validate(userID: userID)
        return profile
    }

    func workspaces(organizationID: String? = nil, trash: Bool = false) async throws -> [AccountWorkspace] {
        struct Page: Decodable {
            let workspaces: [AccountWorkspace]
            let nextCursor: String?
        }
        var result = [AccountWorkspace]()
        var seen = Set<String>()
        var after: String?
        // A page of unpublished registrations can have a cursor and no visible items.
        for _ in 0..<512 {
            var query = [URLQueryItem]()
            if let organizationID { query.append(URLQueryItem(name: "organization", value: organizationID)) }
            if trash { query.append(URLQueryItem(name: "trash", value: "1")) }
            if let after { query.append(URLQueryItem(name: "after", value: after)) }
            let data = try await send("GET", path: "workspaces", query: query)
            let page = try AccountHTTP.decode(Page.self, from: data)
            for workspace in page.workspaces {
                try workspace.validate(organizationID: organizationID, inTrash: trash)
                guard workspace.published || WorktreeProfile.current?.isSync == false,
                      seen.insert(workspace.id).inserted else { throw AccountError.invalid }
                guard result.count < 10_000 else { throw AccountError.size }
                result.append(workspace)
            }
            guard let cursor = page.nextCursor, !cursor.isEmpty else { return result }
            guard cursor.utf8.count <= 1024, cursor != after else { throw AccountError.invalid }
            after = cursor
        }
        throw AccountError.size
    }

    func defaultWorkspace(organizationID: String) async throws -> AccountWorkspace {
        let data = try await send("POST", path: "workspaces/default")
        let value = try AccountHTTP.decode(AccountWorkspace.self, from: data)
        try value.validate(organizationID: organizationID)
        if let id = value.starterCompanyID {
            guard UUID(uuidString: id)?.uuidString == id, id != value.id else { throw AccountError.invalid }
        }
        return value
    }

    func workspace(_ id: String) async throws -> AccountWorkspace {
        guard UUID(uuidString: id)?.uuidString == id else { throw AccountError.invalid }
        let data = try await send("GET", path: "workspaces/" + id)
        let value = try AccountHTTP.decode(AccountWorkspace.self, from: data)
        try value.validate(organizationID: nil)
        guard value.id == id else { throw AccountError.invalid }
        return value
    }

    func register(organizationID: String, name: String, requestID: String) async throws -> AccountWorkspace {
        let body = try JSONEncoder().encode(["organizationID": organizationID, "name": name, "requestID": requestID])
        let data = try await send("POST", path: "workspaces", body: body)
        let value = try AccountHTTP.decode(AccountWorkspace.self, from: data)
        try value.validate(organizationID: organizationID)
        return value
    }

    func updateWorkspace(_ workspace: AccountWorkspace, name: String? = nil,
                         deleted: Bool? = nil) async throws -> AccountWorkspace {
        struct Update: Encodable {
            let revision: Int64
            let name: String?
            let deleted: Bool?
        }
        guard UUID(uuidString: workspace.id)?.uuidString == workspace.id,
              workspace.canManage == true, let revision = workspace.revision,
              (name == nil) != (deleted == nil) else { throw AccountError.invalid }
        let body = try JSONEncoder().encode(Update(revision: revision, name: name, deleted: deleted))
        let data = try await send("PATCH", path: "workspaces/" + workspace.id, body: body)
        let value = try AccountHTTP.decode(AccountWorkspace.self, from: data)
        try value.validate(organizationID: workspace.organizationID, inTrash: deleted == true)
        guard value.id == workspace.id, let next = value.revision, next >= revision,
              name == nil || value.name == name else { throw AccountError.invalid }
        return value
    }

    func logout() async throws {
        _ = try await send("DELETE", path: "session")
    }
}
