import Foundation

extension WorkspaceStore {
    // Versions 4, 5 and 6 store fractional sibling ranks in local, synced and account copies.
    private static let syncSchema = """
        CREATE TABLE sync_state (
            server TEXT NOT NULL, workspace TEXT NOT NULL, cursor INTEGER NOT NULL CHECK(cursor>=0)
        ) STRICT;
        CREATE TABLE sync_versions (
            entry TEXT PRIMARY KEY REFERENCES entries(id), operation TEXT NOT NULL
        ) STRICT;
        CREATE TABLE sync_outbox (
            position INTEGER PRIMARY KEY, operation TEXT NOT NULL UNIQUE, payload TEXT NOT NULL
        ) STRICT;
        CREATE TABLE sync_pending (
            entry TEXT REFERENCES entries(id), position INTEGER REFERENCES sync_outbox(position) ON DELETE CASCADE,
            mergeable INTEGER NOT NULL, PRIMARY KEY(entry,position)
        ) STRICT;
        CREATE INDEX sync_position ON sync_pending(position);
        UPDATE workspace SET version=5;
        """

    func syncBinding() throws -> SyncBinding? {
        let binding = try Self.readBinding(db)
        return binding?.account?.localOnly == true ? nil : binding
    }

    func enableSync(server: String, workspace: String, publish: Bool, account: WorkspaceAccount? = nil) throws {
        guard try !isPrivateRepository else { throw WorkspaceStoreError.invalidEntry }
        let target = try SyncBinding.validated(server: server, workspace: workspace)
        let binding = SyncBinding(server: target.server, workspace: target.workspace, account: account)
        guard AppChannel.current.allows(server: binding.server) else {
            throw WorkspaceIssue("이 앱에서 사용할 수 없는 동기화 서버입니다.")
        }
        try db.transaction {
            if let current = try Self.readBinding(db) {
                guard current == binding else { throw WorkspaceStoreError.conflict }
                return
            }
            if publish, account?.localOnly != true { try checkSeedSize() }
            let all = try entries()
            guard publish || all.isEmpty else { throw WorkspaceStoreError.conflict }
            try db.execute(Self.syncSchema)
            try db.execute(Self.crdtSchema)
            try db.run("INSERT INTO sync_state VALUES(?,?,0)", [binding.server, binding.workspace])
            if let account { try installAccount(account) }
            if publish, account?.localOnly != true {
                let edits = try all.map { entry in
                    var edit = LocalEdit(id: entry.id)
                    if entry.kind == .document {
                        _ = try snapshot(entry.id) { edit.rows.append($0) }
                    }
                    return edit
                }
                try enqueue(edits, workspace: binding.workspace, seed: true)
            }
        }
        onSyncQueued?()
    }

    // Each encoded row carries at least 64 bytes of keys and UUID in addition
    // to the content array. Check the full encoded size again before insertion.
    func checkSeedSize() throws {
        let (entries, rows, bytes) = try db.one("""
            SELECT (SELECT count(*) FROM entries), coalesce(max(n),0), coalesce(sum(bytes),0)
            FROM (SELECT count(*) AS n, sum(length(CAST(content AS BLOB))+64+length(rank)) AS bytes
                  FROM rows GROUP BY document_id)
            """) { try ($0.number(0), $0.number(1), $0.number(2)) }
        guard entries <= SyncOperation.maxEntries, rows <= SyncOperation.maxRows,
              bytes <= SyncOperation.maxBytes else { throw SyncFailure.size }
    }

    func detachSync() throws {
        try db.transaction {
            guard let binding = try Self.readBinding(db) else { return }
            guard binding.account == nil else { throw WorkspaceStoreError.conflict }
            try db.execute("""
                DROP TABLE IF EXISTS sync_previous;
                DROP TABLE IF EXISTS sync_crdt;
                DROP TABLE sync_pending;
                DROP TABLE sync_outbox;
                DROP TABLE sync_versions;
                DROP TABLE sync_state;
                UPDATE workspace SET version=4;
                """)
        }
    }

    func syncCursor() throws -> Int64 {
        guard try syncBinding() != nil else { return 0 }
        let cursor = try db.one("SELECT cursor FROM sync_state") { try $0.number(0) }
        guard cursor >= 0 else { throw WorkspaceStoreError.corrupt }
        return cursor
    }

    func pendingSync() throws -> String? {
        guard try syncBinding() != nil else { return nil }
        return try db.query("SELECT payload FROM sync_outbox ORDER BY position LIMIT 1") {
            try $0.string(0)
        }.first
    }

    struct LocalEdit {
        let id: String
        var hints: [String: CRDTEditHint] = [:]
        var rows: [SyncRow] = []
        var removed: [String] = []
        var previous: [StoredRow] = []
        var previousEntry: (name: String, parent: String?)?
        var layoutChanged = false
        var mergeable: Bool { !layoutChanged && removed.isEmpty && !rows.isEmpty }
    }

    // All user writes pass here. The signal is dispensable, the durable edit is not.
    func localWrite<T>(creating page: WorkspaceEntry? = nil, parent: String? = nil,
                       _ write: (inout [LocalEdit]) throws -> T) throws -> T {
        var queued = false
        let result = try db.transaction {
            var edits: [LocalEdit] = []
            let folder = try ensureDraftParent(parent)
            let creation = try page.map { item in
                guard item.kind == .document, item.revision == 1, try !Self.hasDocumentScope(db),
                      try isPrivateRepository == item.isPrivateEntry else {
                    throw WorkspaceStoreError.invalidEntry
                }
                if item.isPrivateEntry {
                    guard item.parent == nil, item.name.utf8.count <= 1024 else {
                        throw WorkspaceStoreError.invalidEntry
                    }
                    guard try entries().count < Self.maxPrivateTabs else {
                        throw WorkspaceIssue("사용하지 않는 탭을 닫고 다시 시도하세요.")
                    }
                }
                let title = WorkspaceRow(depth: 0, content: [.init(type: .text, text: item.name)])
                return try insert(item, rows: [title])
            }
            let result = try write(&edits)
            if folder != nil && edits.count != 1 { throw WorkspaceStoreError.invalidEntry }
            if let creation {
                guard edits.count == 1, let source = edits.first,
                      source.rows.contains(where: { $0.content.contains { $0.fileID == creation.id } }) else {
                    throw WorkspaceStoreError.invalidRows
                }
                if page?.isPrivateEntry == true {
                    try copyDraftParent(from: source.id, to: creation.id)
                    if page?.visibility == .personal { try markPrivateDocumentSaved(creation.id) }
                }
            }
            if !edits.isEmpty, let binding = try syncBinding() {
                // An older client may have connected a local package since this window opened.
                guard AppChannel.current.allows(server: binding.server) else {
                    throw WorkspaceIssue("워크스페이스가 다른 환경의 서버에 연결되어 저장을 중단했습니다.")
                }
                // The link and its target commit together locally. Only the source has a
                // predecessor, so queue it separately for replay against concurrent edits.
                if let creation { try enqueue([creation], workspace: binding.workspace, seed: false) }
                // Two devices can create the same parent offline. Keep its receipt independent
                // of each child, including a document move that may need to replay text edits.
                if let folder { try enqueue([folder], workspace: binding.workspace, seed: false) }
                try enqueue(edits, workspace: binding.workspace, seed: false)
                queued = true
            }
            return result
        }
        if queued { onSyncQueued?() }
        return result
    }

    // The latest local token includes unacknowledged operations. Each subsequent
    // offline edit therefore names its actual predecessor, not a stale server head.
    func syncVersion(_ entry: String) throws -> String? {
        try db.query("SELECT operation FROM sync_versions WHERE entry=?", [entry]) {
            try $0.string(0)
        }.first
    }

    func setSyncVersion(_ entry: String, _ operation: String) throws {
        try db.run("""
            INSERT INTO sync_versions VALUES(?,?)
            ON CONFLICT(entry) DO UPDATE SET operation=excluded.operation
            """, [entry, operation])
    }

    func outgoing(_ changes: [SyncChange], workspace: String, seed: Bool) throws -> SyncOperation {
        var assets: [String: SyncAsset] = [:]
        func hash(_ id: String) throws -> String {
            if let asset = assets[id] { return asset.hash }
            let asset = try db.one("SELECT hash,size,format FROM assets WHERE id=?", [id]) {
                try SyncAsset(hash: $0.string(0), size: $0.number(1), format: $0.string(2))
            }
            assets[id] = asset
            return asset.hash
        }
        let wire = try changes.map { edit in
            let rows = try edit.rows.map { row in
                guard row.content.contains(where: { $0.assetID != nil }) else { return row }
                let content = try row.content.map { part in
                    var part = part
                    part.assetID = try part.assetID.map(hash)
                    return part
                }
                return SyncRow(id: row.id, parent: row.parent, rank: row.rank, content: content, crdt: row.crdt)
            }
            return try SyncChange(id: edit.id, base: edit.base, kind: edit.kind, parent: edit.parent, name: edit.name,
                                  asset: edit.asset.map(hash), rows: rows, removed: edit.removed)
        }
        return SyncOperation(workspace: workspace, operation: UUID().uuidString, seed: seed,
                             changes: wire, assets: assets.values.sorted { $0.hash < $1.hash })
    }

    private func enqueue(_ edits: [LocalEdit], workspace: String, seed: Bool) throws {
        let (changes, previous) = try prepareEdits(edits)
        let operation = try outgoing(changes, workspace: workspace, seed: seed)
        let payload = try operation.outboxPayload()
        if seed {
            guard payload.utf8.count <= SyncOperation.maxBytes else { throw SyncFailure.size }
            for asset in operation.assets { try asset.validate() }
        }
        let position = try db.one("INSERT INTO sync_outbox(operation,payload) VALUES(?,?) RETURNING position",
                                  [operation.operation, payload]) { try $0.number(0) }
        try recordPrevious(previous, at: position, changes: changes)
        for edit in edits {
            let canMerge = !seed && edits.count == 1 && edit.mergeable && changes[0].base != nil
            try db.run("INSERT INTO sync_pending VALUES(?,?,?)", [edit.id, String(position), canMerge ? "1" : "0"])
            try setSyncVersion(edit.id, operation.operation)
        }
    }
}
