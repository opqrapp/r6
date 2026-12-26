import Foundation

struct CommentPage: Decodable, Sendable {
    let events: [CommentEvent]
    let hasMore: Bool
}

extension SyncEndpoint {
    private func commentResponse<T: Decodable>(_ request: URLRequest, _ type: T.Type,
                                                maximum: Int64 = 4 << 20) async throws -> T {
        let url = try await download(request, maximum: maximum)
        defer { try? FileManager.default.removeItem(at: url) }
        try Task.checkCancellation()
        return try AccountHTTP.decode(type, from: Data(contentsOf: url, options: .mappedIfSafe))
    }

    func commentMembers() async throws -> [CommentMember] {
        guard let account = binding.account else { throw SyncFailure.authentication }
        let directory = try await commentResponse(request("GET", "members"), MemberDirectory.self)
        return try directory.validated(for: account.userID)
    }

    func comments(after cursor: Int64, wait: Bool) async throws -> CommentPage {
        guard cursor >= 0 else { throw SyncFailure.invalid }
        let query = [URLQueryItem(name: "after", value: String(cursor)),
                     URLQueryItem(name: "wait", value: wait ? "20" : "0")]
        let page = try await commentResponse(request("GET", "comments", query: query), CommentPage.self)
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
