import Foundation

struct PrivateTabHead: Decodable, Sendable {
    let id: String
    let revision: Int64
    let otherOpen: Bool
    let sealed: Bool
    let sealedByMe: Bool
}

enum PrivateTabAction: String, Codable {
    case write, close, seal, release, finish
}

extension SyncEndpoint {
    struct ListedTabs: Decodable, Sendable {
        let tabs: [PrivateTabHead]
        let folder: DraftFolder?
    }

    private struct Presence: Encodable {
        let clientID: String
        let open: [String]
        let folder: DraftFolder?
    }

    private struct Mutation: Encodable {
        let clientID: String
        let base: Int64
        let action: PrivateTabAction
        let data: Data?
        let force: Bool
    }

    private struct Receipt: Decodable {
        let id: String
        let revision: Int64
    }

    private struct Document: Decodable {
        let id: String
        let revision: Int64
        let data: Data
    }

    private func privatePost(_ path: String, _ value: some Encodable) throws -> URLRequest {
        var post = try request("POST", path)
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        post.httpBody = try encoder.encode(value)
        return post
    }

    private func privateResponse<T: Decodable>(_ request: URLRequest, maximum: Int64) async throws -> T {
        let url = try await download(request, maximum: maximum)
        defer { try? FileManager.default.removeItem(at: url) }
        try Task.checkCancellation()
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url, options: .mappedIfSafe))
    }

    func privateTabIndex(clientID: String, open: [String]) async throws -> [PrivateTabHead] {
        try await privateTabListing(clientID: clientID, open: open, folder: nil).tabs
    }

    func privateTabListing(clientID: String, open: [String], folder: DraftFolder?) async throws -> ListedTabs {
        guard open.count <= WorkspaceStore.maxPrivateTabs else { throw SyncFailure.size }
        let post = try privatePost("private-tabs", Presence(clientID: clientID, open: open, folder: folder))
        let result: ListedTabs = try await privateResponse(post, maximum: 128 << 10)
        var ids = Set<String>()
        guard result.tabs.count <= WorkspaceStore.maxPrivateTabs else { throw SyncFailure.invalid }
        for item in result.tabs {
            guard UUID(uuidString: item.id)?.uuidString == item.id, ids.insert(item.id).inserted,
                  item.revision > 0, !item.sealedByMe || item.sealed else { throw SyncFailure.invalid }
        }
        try result.folder?.validate()
        return result
    }

    func privateTabContent(_ id: String) async throws -> PrivateTabContent {
        guard UUID(uuidString: id)?.uuidString == id else { throw SyncFailure.invalid }
        let get = try request("GET", "private-tabs/" + id)
        let doc: Document = try await privateResponse(get, maximum: 96 << 20)
        guard doc.id == id, doc.revision > 0 else { throw SyncFailure.invalid }
        return try PrivateTabContent(data: doc.data, revision: doc.revision)
    }

    @discardableResult
    func updatePrivateTab(_ id: String, clientID: String, base: Int64, action: PrivateTabAction,
                          data: Data? = nil, force: Bool = false) async throws -> Int64 {
        guard UUID(uuidString: id)?.uuidString == id, base >= 0, (data != nil) == (action == .write),
              !force || action == .close else { throw SyncFailure.invalid }
        guard (data?.count ?? 0) <= SyncOperation.maxBytes else { throw SyncFailure.size }
        let (expected, overflow) = base.addingReportingOverflow(action == .write ? 1 : 0)
        guard !overflow else { throw SyncFailure.invalid }
        let body = Mutation(clientID: clientID, base: base, action: action, data: data, force: force)
        let post = try privatePost("private-tabs/" + id, body)
        let receipt: Receipt = try await privateResponse(post, maximum: 4096)
        guard receipt.id == id, receipt.revision == expected else { throw SyncFailure.invalid }
        return receipt.revision
    }
}
