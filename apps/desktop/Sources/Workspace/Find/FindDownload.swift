import Foundation

private struct FindPage: Decodable {
    struct Entry: Decodable {
        let id: String
        let parent: String?
        let name: String
        let kind: String
    }

    struct Row: Decodable {
        let id: String
        let documentID: String
        let parent: String?
        let previous: String?
        let content: [WorkspacePart]
    }

    struct Message: Decodable {
        let id: String
        let documentID: String
        let threadID: String
        let body: String
        let rowID: String?
        let start: Int?
    }

    let workspace: String
    let seq: Int64
    let commentSeq: Int64
    let entries: [Entry]
    let rows: [Row]
    let comments: [Message]
    let nextCursor: String?

    var version: FindSnapshot.Version { .init(rows: seq, comments: commentSeq) }
}

extension FindSource {
    func remote(ifChangedSince known: FindSnapshot.Version?) async throws -> FindSnapshot? {
        guard let endpoint else { return nil }
        do {
            return try await pages(from: endpoint, unless: known)
        } catch WorkspaceStoreError.conflict {
            // A write invalidates a multi-page snapshot. Retry once from a consistent head.
            try Task.checkCancellation()
            return try await pages(from: endpoint, unless: known)
        }
    }

    private func pages(from endpoint: SyncEndpoint, unless known: FindSnapshot.Version?) async throws -> FindSnapshot? {
        var result = FindSnapshot()
        var entries = [WorkspaceEntry]()
        var paths: [String: String]?
        var cursor: String?
        var headings = FindRowHeadings()
        var documents = [String: String]()
        var order = FindRowOrder()
        var messages = Set<String>()
        var remaining = 256 << 20
        repeat {
            try Task.checkCancellation()
            var query: [URLQueryItem] = []
            if let cursor {
                query.append(.init(name: "after", value: cursor))
            } else if let known {
                query.append(.init(name: "seq", value: String(known.rows)))
                query.append(.init(name: "commentSeq", value: String(known.comments)))
            }
            let request = try endpoint.request("GET", "search-text", query: query)
            let url = try await endpoint.download(request, maximum: (64 << 20) + 4096)
            defer { try? FileManager.default.removeItem(at: url) }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard data.count <= remaining else { throw SyncFailure.size }
            remaining -= data.count
            let page = try JSONDecoder().decode(FindPage.self, from: data)
            guard page.workspace == id, page.seq >= 0, page.commentSeq >= 0,
                  result.version == nil || page.version == result.version else { throw SyncFailure.invalid }
            if page.version == known { return nil }
            result.version = page.version
            for entry in page.entries {
                guard paths == nil, let kind = WorkspaceEntry.Kind(rawValue: entry.kind),
                      entries.count < SyncOperation.maxEntries,
                      documentID == nil || (entry.id == documentID && kind == .document && entry.parent == nil)
                else { throw SyncFailure.invalid }
                entries.append(WorkspaceEntry(id: entry.id, parent: entry.parent, name: entry.name, kind: kind))
            }
            if paths == nil, !page.rows.isEmpty || !page.comments.isEmpty || page.nextCursor == nil {
                paths = try self.paths(entries)
                documents = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.name) })
                entries.removeAll { !includeTitles || $0.kind != .document }
            }
            for row in page.rows {
                let content = WorkspaceRow(id: row.id, depth: 0, content: row.content)
                guard let path = paths?[row.documentID], UUID(uuidString: row.id) != nil,
                      headings.insert(row.id, in: row.documentID, parent: row.parent, title: content.navigationTitle) else {
                    throw SyncFailure.invalid
                }
                guard messages.isEmpty else { throw SyncFailure.invalid }
                result.append(content, in: id, document: row.documentID, path: path)
                order.append(id: row.id, document: row.documentID, parent: row.parent,
                             previous: row.previous, through: result.items.count)
            }
            for message in page.comments {
                guard let path = paths?[message.documentID], UUID(uuidString: message.id) != nil,
                      UUID(uuidString: message.threadID) != nil, messages.insert(message.id).inserted else {
                    throw SyncFailure.invalid
                }
                var anchor: FindItem.Anchor?
                if let row = message.rowID, let start = message.start,
                   headings.contains(row, in: message.documentID), (0...(64 << 20)).contains(start) {
                    anchor = FindItem.Anchor(row: row, offset: start)
                }
                result.append(message.body, message: message.id, thread: message.threadID, in: id,
                              document: message.documentID, path: path, anchor: anchor)
            }
            if let next = page.nextCursor {
                guard next != cursor, (1...512).contains(next.utf8.count),
                      !page.entries.isEmpty || !page.rows.isEmpty || !page.comments.isEmpty else {
                    throw SyncFailure.invalid
                }
            }
            cursor = page.nextCursor
        } while cursor != nil
        guard try order.apply(to: &result.items) else { throw SyncFailure.invalid }
        try headings.apply(to: &result.items, documents: documents)
        // Only add titles after reconstructing the server's row offsets.
        for entry in entries {
            try Task.checkCancellation()
            guard let path = paths?[entry.id] else { throw SyncFailure.invalid }
            result.appendTitle(entry.name, in: id, document: entry.id, path: path)
        }
        return result
    }
}
