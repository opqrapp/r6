import Foundation

/// Recorded atomically with incoming rows. An acknowledged local revision can lag a live edit.
struct PrivateTabVersion: Equatable {
    var local: Int64 = 0
    var remote: Int64 = 0
    var pending: PrivateTabAction?
    var sentRevision: Int64?
    var sentDigest: String?
    var pendingClose: Bool { pending == .close || pending == .finish }
}

extension WorkspaceStore {
    func privateTabClient() throws -> String {
        try db.execute("""
            CREATE TABLE IF NOT EXISTS private_client (
                slot INTEGER PRIMARY KEY CHECK(slot=1), id TEXT NOT NULL
            ) STRICT;
            CREATE TABLE IF NOT EXISTS private_versions (
                id TEXT PRIMARY KEY, local INTEGER NOT NULL CHECK(local>=0),
                remote INTEGER NOT NULL CHECK(remote>=0), pending TEXT, sent INTEGER, digest TEXT
            ) STRICT;
            """)
        try db.run("INSERT OR IGNORE INTO private_client VALUES(1,?)", [UUID().uuidString])
        let id = try db.one("SELECT id FROM private_client") { try $0.string(0) }
        guard UUID(uuidString: id)?.uuidString == id else { throw WorkspaceStoreError.corrupt }
        return id
    }

    func privateTabVersions(matching id: String? = nil) throws -> [String: PrivateTabVersion] {
        let exists = try db.one("SELECT count(*) FROM sqlite_schema WHERE type='table' AND name='private_versions'") {
            try $0.number(0)
        }
        guard exists == 1 else { return [:] }
        let sql = "SELECT id,local,remote,pending,sent,digest FROM private_versions"
        let rows = try db.query(id == nil ? sql : sql + " WHERE id=?", id.map { [$0] } ?? []) { row in
            let id = try row.string(0)
            let action = try row.optional(3)
            let digest = try row.optional(5)
            let pending = action.flatMap(PrivateTabAction.init(rawValue:))
            guard action == pending?.rawValue, UUID(uuidString: id)?.uuidString == id else {
                throw WorkspaceStoreError.corrupt
            }
            let state = try PrivateTabVersion(local: row.number(1), remote: row.number(2), pending: pending,
                                              sentRevision: digest == nil ? nil : row.number(4), sentDigest: digest)
            return (id, state)
        }
        return Dictionary(uniqueKeysWithValues: rows)
    }

    func recordPrivateTab(_ id: String, _ version: PrivateTabVersion?) throws {
        guard let version else { return try db.run("DELETE FROM private_versions WHERE id=?", [id]) }
        assert(version.local >= 0 && version.remote >= 0)
        try db.run("INSERT OR REPLACE INTO private_versions VALUES(?,?,?,?,?,?)",
                   [id, String(version.local), String(version.remote), version.pending?.rawValue,
                    version.sentRevision.map(String.init), version.sentDigest])
    }

    func privateRevision(_ id: String) throws -> Int64? {
        try db.query("SELECT revision FROM entries WHERE kind='document' AND id=?", [id]) { try $0.number(0) }.first
    }
}

extension WorkspaceStore {
    func pendingSavedDocuments() throws -> [WorkspaceEntry] {
        let saved = try savedDocumentIDs()
        guard !saved.isEmpty else { return [] }
        let versions = try privateTabVersions()
        return try entries().filter { saved.contains($0.id) && versions[$0.id]?.local != $0.revision }
    }

    func privateTabVersion(_ id: String) throws -> PrivateTabVersion {
        try privateTabVersions(matching: id)[id] ?? PrivateTabVersion()
    }

    func queuePrivateClose(_ id: String, action: PrivateTabAction) throws {
        try db.transaction { try recordPrivateClose(id, action: action) }
    }

    func recordPrivateClose(_ id: String, action: PrivateTabAction) throws {
        assert(action == .close || action == .finish)
        var version = try privateTabVersion(id)
        version.pending = action
        try recordPrivateTab(id, version)
        try deletePrivateRows(id)
    }
}
