import Foundation

struct CommentPage: Decodable, Sendable {
    let events: [CommentEvent]
    let hasMore: Bool
    let supportsMentionRanges: Bool?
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
        struct Directory: Decodable { let members: [CommentMember] }
        guard let account = binding.account else { throw SyncFailure.authentication }
        var query = [URLQueryItem]()
        if let documentID {
            guard UUID(uuidString: documentID)?.uuidString == documentID else { throw SyncFailure.invalid }
            query.append(URLQueryItem(name: "document", value: documentID))
        }
        let members = try await commentResponse(request("GET", "members", query: query), Directory.self).members
        guard members.count <= 1024, members.allSatisfy(\.isValid),
              Set(members.map(\.userID)).count == members.count,
              members.contains(where: { $0.userID == account.userID }) else { throw AccountError.invalid }
        return members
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

    func submitComment(_ operation: CommentOperation) async throws -> Int64 {
        struct Receipt: Decodable { let seq: Int64 }
        try operation.validate()
        var post = try request("POST", "comments")
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        post.httpBody = try JSONEncoder().encode(operation)
        guard let bytes = post.httpBody?.count, bytes <= 128 << 10 else { throw SyncFailure.size }
        let receipt = try await commentResponse(post, Receipt.self, maximum: 4096)
        guard receipt.seq > 0 else { throw SyncFailure.invalid }
        return receipt.seq
    }
}
