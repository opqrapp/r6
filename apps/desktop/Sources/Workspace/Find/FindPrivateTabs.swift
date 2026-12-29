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
                            revision: Int64?) throws -> FindPrivateTab {
        var result = FindSnapshot()
        var headings = FindRowHeadings()
        try result.append(rows, in: id, document: document, path: title + " › " + name, headings: &headings)
        try headings.apply(to: &result.items, documents: [document: name])
        for index in result.items.indices {
            result.items[index].isPrivateTab = true
            result.items[index].privateRevision = revision
        }
        return FindPrivateTab(revision: revision, items: result.items)
    }

    func privateTabs(in personal: WorkspaceStore, editing: [String: Editing]?,
                     excluding published: Set<String>) throws -> [String: FindPrivateTab] {
        try personal.db.transaction(write: false) {
            let versions = try personal.privateTabVersions()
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
                tabs[entry.id] = try privateTab(entry.id, name: entry.name, rows: rows, revision: revision)
            }
            return tabs
        }
    }

    // An unopened workspace has no sync worker. Read as the signed-in author,
    // without advertising that a search preview is an editing device.
    func remotePrivateTabs(known: [String: FindPrivateTab]) async throws -> [String: FindPrivateTab] {
        guard let endpoint else { return known }
        let heads: [PrivateTabHead]
        do {
            heads = try await endpoint.privateTabIndex(clientID: UUID().uuidString, open: [])
        } catch SyncFailure.rejected(404) {
            return known // A server predating private tabs still serves ordinary search results.
        }
        var tabs = known.filter { $0.value.revision == nil }
        var remaining = 256 << 20
        for head in heads where tabs[head.id] == nil {
            try Task.checkCancellation()
            if let cached = known[head.id], cached.revision == head.revision {
                tabs[head.id] = cached
                continue
            }
            do {
                let document = try await endpoint.privateTabContent(head.id)
                guard document.byteCount <= remaining else { throw SyncFailure.size }
                remaining -= document.byteCount
                tabs[head.id] = try privateTab(head.id, name: document.name, rows: document.rows,
                                               revision: document.revision)
            } catch SyncFailure.rejected(410) {
                continue // Closed after the index was read.
            }
        }
        return tabs
    }
}
