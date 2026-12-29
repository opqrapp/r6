import Foundation

/// Private revisions advance independently of the workspace cursor. A nil revision
/// protects local edits and pending closures from a stale server response.
struct FindPrivateTab: Sendable {
    let revision: Int64?
    let items: [FindItem]

    static let closing = FindPrivateTab(revision: nil, items: [])
}

extension FindSource {
    private func privateTab(_ document: String, name: String, rows: [WorkspaceRow],
                            revision: Int64?, saved: Bool, path: String?, threads: [CommentThread]) throws -> FindPrivateTab {
        var result = FindSnapshot()
        var headings = FindRowHeadings()
        let path = path ?? title + " › " + name
        try result.append(rows, in: id, document: document, path: path, headings: &headings)
        for thread in threads {
            let anchor = thread.anchor.segments.first.map { FindItem.Anchor(row: $0.rowID, offset: $0.start) }
            for message in thread.messages where !message.deleted {
                result.append(message.body, message: message.id, thread: thread.id, in: id,
                              document: document, path: path, anchor: anchor)
            }
        }
        try headings.apply(to: &result.items, documents: [document: name])
        for index in result.items.indices {
            result.items[index].visibility = saved ? .personal : .draft
            result.items[index].privateRevision = revision
        }
        return FindPrivateTab(revision: revision, items: result.items)
    }

    func privateTabs(in personal: WorkspaceStore, editing: [String: Editing]?,
                     paths: [String: String], excluding published: Set<String>) throws -> [String: FindPrivateTab] {
        try personal.db.transaction(write: false) {
            let versions = try personal.privateTabVersions()
            let saved = try personal.savedDocumentIDs()
            let threads = try Dictionary(grouping: CommentStore(personal).threads(), by: \.documentID)
            var tabs = [String: FindPrivateTab]()
            for (id, version) in versions where version.pendingClose { tabs[id] = .closing }
            for entry in try personal.entries() where entry.kind == .document {
                try Task.checkCancellation()
                guard tabs[entry.id] == nil, !published.contains(entry.id) else { continue }
                let rows: [WorkspaceRow]
                var revision: Int64?
                if let live = editing?[entry.id], live.isPrivateTab {
                    rows = try live.content.rows(live.rows)
                } else {
                    rows = try personal.snapshot(entry.id).rows
                    if let version = versions[entry.id], entry.revision == version.local, version.remote > 0 {
                        revision = version.remote
                    }
                }
                tabs[entry.id] = try privateTab(entry.id, name: entry.name, rows: rows, revision: revision,
                                                saved: saved.contains(entry.id), path: paths[entry.id],
                                                threads: threads[entry.id] ?? [])
            }
            return tabs
        }
    }

    // An unopened workspace has no sync worker. Read as the signed-in author,
    // without advertising that a search preview is an editing device.
    func remotePrivateTabs(known: [String: FindPrivateTab]) async throws -> [String: FindPrivateTab] {
        guard let endpoint else { return known }
        let index: SyncEndpoint.ListedTabs
        do {
            index = try await endpoint.privateTabListing(clientID: UUID().uuidString, open: [], folder: nil)
        } catch SyncFailure.rejected(404) {
            return known // A server predating private tabs still serves ordinary search results.
        }
        var tabs = known.filter { $0.value.revision == nil }
        var remaining = 256 << 20
        for head in index.tabs where tabs[head.id] == nil {
            try Task.checkCancellation()
            if let cached = known[head.id], cached.revision == head.revision {
                tabs[head.id] = cached
                continue
            }
            do {
                let document = try await endpoint.privateTabContent(head.id)
                guard document.byteCount <= remaining else { throw SyncFailure.size }
                remaining -= document.byteCount
                let folder = document.location == nil && index.folder?.deleted == false ? index.folder?.name : nil
                let path = [title, folder, document.name].compactMap { $0 }.joined(separator: " › ")
                let threads = try DraftComment.searchThreads(document.comments ?? [], in: head.id)
                tabs[head.id] = try privateTab(head.id, name: document.name, rows: document.rows,
                                               revision: document.revision, saved: document.isSaved, path: path,
                                               threads: threads)
            } catch SyncFailure.rejected(410) {
                continue // Closed after the index was read.
            }
        }
        return tabs
    }
}
