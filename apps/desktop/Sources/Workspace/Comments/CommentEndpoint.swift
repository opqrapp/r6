import Foundation

struct CommentPage: Decodable, Sendable {
    let events: [CommentEvent]
    let hasMore: Bool
    let supportsMentionRanges: Bool?
    let supportsAgents: Bool?
    var supportsAgentEdits: Bool?
    var supportsAssignments: Bool?
    var supportsRowMentions: Bool?

    func submission(_ operation: CommentOperation) throws -> CommentOperation {
        var outgoing = operation
        if outgoing.anchor?.emptyRow == true, supportsAgents != true || supportsAgentEdits != true {
            throw WorkspaceStoreError.conflict
        }
        if supportsMentionRanges != true { outgoing.mentionRanges = nil }
        if supportsAssignments != true { outgoing.assignment = nil }
        if supportsRowMentions != true { outgoing.anchor?.rowMention = nil }
        if supportsAgents != true {
            guard outgoing.agentRevisions == nil else { throw WorkspaceStoreError.conflict }
            outgoing.anchor?.withoutSelection = nil
        }
        return outgoing
    }
}

// Capabilities are negotiated at send time, outside the durable comment and its receipt.
struct CommentSubmission: Encodable {
    private enum CodingKeys: CodingKey { case agentEdits }
    private let operation: CommentOperation
    private let agentEdits: Bool

    init(_ operation: CommentOperation, on page: CommentPage?) throws {
        guard page != nil || operation.anchor?.emptyRow != true else { throw WorkspaceStoreError.conflict }
        self.operation = try page?.submission(operation) ?? operation
        try self.operation.validate()
        agentEdits = page?.supportsAgentEdits == true && operation.targetID == nil && operation.agentRevisions != nil
    }

    func encode(to encoder: Encoder) throws {
        try operation.encode(to: encoder)
        if agentEdits {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(true, forKey: .agentEdits)
        }
    }
}

struct CommentDirectory: Decodable, Sendable {
    let members: [CommentMember]
    let agents: [OrganizationAgent]?

    func choices(userID: String) throws -> [CommentMember] {
        let agents = agents ?? []
        guard members.count <= 1024, agents.count <= 32,
              members.allSatisfy({ !$0.isAgent && $0.isValid }),
              members.contains(where: { $0.userID == userID }) else { throw AccountError.invalid }
        var choices = members
        for agent in agents {
            try agent.validate(admin: false)
            choices.append(CommentMember(userID: agent.id, email: agent.name, agentRevision: agent.revision))
        }
        guard Set(choices.map(\.userID)).count == choices.count else { throw AccountError.invalid }
        return choices
    }
}

extension SyncEndpoint {
    private func commentResponse<T: Decodable>(_ request: URLRequest, _ type: T.Type,
                                                maximum: Int64 = 4 << 20, wait: Bool = false) async throws -> T {
        let url = try await download(request, maximum: maximum, wait: wait)
        defer { try? FileManager.default.removeItem(at: url) }
        try Task.checkCancellation()
        return try AccountHTTP.decode(type, from: Data(contentsOf: url, options: .mappedIfSafe))
    }

    func commentMembers(documentID: String? = nil) async throws -> [CommentMember] {
        guard let account = binding.account else { throw SyncFailure.authentication }
        var query = [URLQueryItem]()
        if let documentID {
            guard UUID(uuidString: documentID)?.uuidString == documentID else { throw SyncFailure.invalid }
            query.append(URLQueryItem(name: "document", value: documentID))
        }
        let directory = try await commentResponse(request("GET", "members", query: query), CommentDirectory.self)
        return try directory.choices(userID: account.userID)
    }

    func comments(after cursor: Int64, wait: Bool) async throws -> CommentPage {
        guard cursor >= 0 else { throw SyncFailure.invalid }
        let query = [URLQueryItem(name: "after", value: String(cursor)),
                     URLQueryItem(name: "wait", value: wait ? "20" : "0")]
        let page = try await commentResponse(request("GET", "comments", query: query),
                                             CommentPage.self, wait: wait)
        guard page.events.count <= 16, !page.hasMore || !page.events.isEmpty else { throw SyncFailure.invalid }
        return page
    }

    func submitComment(_ operation: CommentOperation, on page: CommentPage? = nil) async throws -> Int64 {
        struct Receipt: Decodable { let seq: Int64 }
        let submission = try CommentSubmission(operation, on: page)
        var post = try request("POST", "comments")
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        post.httpBody = try JSONEncoder().encode(submission)
        guard let bytes = post.httpBody?.count, bytes <= 128 << 10 else { throw SyncFailure.size }
        let receipt = try await commentResponse(post, Receipt.self, maximum: 4096)
        guard receipt.seq > 0 else { throw SyncFailure.invalid }
        return receipt.seq
    }

    func agentRuns(document: String, thread: String) async throws -> CommentAgentPage {
        let query = [URLQueryItem(name: "document", value: document), URLQueryItem(name: "thread", value: thread)]
        let page = try await commentResponse(request("GET", "agent-runs", query: query), CommentAgentPage.self)
        try page.validate()
        return page
    }

    func performAgentAction(_ action: CommentAgentAction, id: String) async throws {
        guard UUID(uuidString: id)?.uuidString == id else { throw SyncFailure.invalid }
        let url = try await download(request("POST", "agent-runs/\(id)/\(action.rawValue)"), maximum: 4096)
        try? FileManager.default.removeItem(at: url)
    }
}
