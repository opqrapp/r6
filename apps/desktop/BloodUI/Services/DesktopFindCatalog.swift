import Foundation

// Each monitor uses its own read-only connection. All commits, including our
// own autosaves, are external to that connection and advance data_version.
actor DesktopFindCatalog {
    private struct Monitor {
        let store: WorkspaceStore
        let identity: NSObject
        let version: Int64

        init(_ store: WorkspaceStore) throws {
            self.store = store
            identity = try Self.identity(store)
            version = try Self.version(store)
        }

        private static func identity(_ store: WorkspaceStore) throws -> NSObject {
            let file = store.url.appendingPathComponent("workspace.sqlite")
            guard let id = try file.resourceValues(forKeys: [.fileResourceIdentifierKey])
                .fileResourceIdentifier as? NSObject else { throw WorkspaceStoreError.conflict }
            return id
        }

        private static func version(_ store: WorkspaceStore) throws -> Int64 {
            try store.db.one("PRAGMA data_version") { try $0.number(0) }
        }

        func unchanged() throws -> Bool {
            try Self.identity(store) == identity && Self.version(store) == version
        }
    }

    private struct Entry {
        let id: String
        let title: String
        let documentID: String?
        let includeTitles: Bool
        let copy: FindSource.Copy
        let workspace: Monitor
        let personal: Monitor?
        let snapshot: FindSnapshot

        func valid(for request: FindSource) throws -> Bool {
            guard request.id == id, request.title == title,
                  request.copy == copy, request.documentID == documentID,
                  request.includeTitles == includeTitles,
                  try workspace.unchanged() else { return false }
            if let personal { return try personal.unchanged() }
            return try workspace.store.existingPrivateTabStore() == nil
        }
    }

    private var entries = [String: Entry]()
    #if R6_BLOOD_TESTS
    private(set) var hits = 0
    #endif

    func local(_ source: FindSource) async throws -> FindSnapshot {
        try Task.checkCancellation()
        guard let copy = source.copy else { return FindSnapshot() }
        if let entry = entries[source.id], (try? entry.valid(for: source)) == true {
            #if R6_BLOOD_TESTS
            hits += 1
            #endif
            return entry.snapshot
        }
        entries.removeValue(forKey: source.id)
        // Cache only local snapshots. Remote grants and pending changes are
        // still reconciled by the caller on every search.
        guard entries.count < 4,
              let workspace = try? Monitor(WorkspaceStore(url: copy.url, create: false, readOnly: true))
        else { return try await source.local(editing: nil) }
        let personal: Monitor?
        do { personal = try workspace.store.existingPrivateTabStore().map(Monitor.init) }
        catch { return try await source.local(editing: nil) }
        let snapshot = try await source.local(editing: nil)
        try Task.checkCancellation()
        let entry = Entry(id: source.id, title: source.title, documentID: source.documentID,
                          includeTitles: source.includeTitles, copy: copy,
                          workspace: workspace, personal: personal, snapshot: snapshot)
        // A write or private-tab creation during the read must also invalidate it.
        if entries.count < 4, fits(snapshot), (try? entry.valid(for: source)) == true {
            entries[source.id] = entry
        }
        return snapshot
    }

    private func fits(_ snapshot: FindSnapshot) -> Bool {
        var count = 0
        var bytes = 0
        for group in [snapshot.items] + snapshot.privateTabs.values.map(\.items) {
            count += group.count
            if count > 50_000 { return false }
            for item in group {
                bytes += item.text.utf8.count
                if bytes > 16 << 20 { return false }
            }
        }
        return true
    }
}
