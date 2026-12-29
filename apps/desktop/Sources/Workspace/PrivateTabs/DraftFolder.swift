import Foundation

/// This record travels only in the author's private tab index, including when no tabs remain.
struct DraftFolder: Codable, Equatable, Sendable {
    let id: String
    var name: String
    var parent: String?
    var deleted: Bool
    var revision: Int64
    var pending = false

    private enum CodingKeys: String, CodingKey { case id, name, parent, deleted, revision }

    func validate() throws {
        guard UUID(uuidString: id)?.uuidString == id, revision >= 0, name.utf8.count <= 1024 else {
            throw WorkspaceStoreError.invalidEntry
        }
        try WorkspaceStore.validateName(name, parent: nil, in: [])
        if let parent, parent == id || UUID(uuidString: parent)?.uuidString != parent {
            throw WorkspaceStoreError.invalidEntry
        }
    }
}

// An absent location follows the dedicated folder across renames and devices.
// An explicit location with no parent means the user moved the document to the root.
struct DraftLocation: Codable, Sendable {
    let parent: String?
}

extension WorkspaceStore {
    func installDraftSchema() throws {
        guard try isPrivateRepository, try Self.readBinding(db) == nil else { throw WorkspaceStoreError.invalidEntry }
        // A private document's parent is in draft_locations. All entries.parent values
        // are NULL, so the workspace's sibling index would compare unrelated folders.
        try db.execute("""
            CREATE TABLE IF NOT EXISTS draft_folder (
                slot INTEGER PRIMARY KEY CHECK(slot=1), id TEXT NOT NULL, name TEXT NOT NULL,
                parent TEXT, deleted INTEGER NOT NULL CHECK(deleted IN (0,1)),
                revision INTEGER NOT NULL CHECK(revision >= 0), pending INTEGER NOT NULL CHECK(pending IN (0,1))
            ) STRICT;
            CREATE TABLE IF NOT EXISTS draft_locations (
                id TEXT PRIMARY KEY REFERENCES entries(id) ON DELETE CASCADE, parent TEXT
            ) STRICT;
            CREATE TABLE IF NOT EXISTS saved_private_documents (
                id TEXT PRIMARY KEY REFERENCES entries(id) ON DELETE CASCADE
            ) STRICT;
            DROP INDEX IF EXISTS sibling_names;
            """)
    }

    func savedDocumentIDs() throws -> Set<String> {
        // An existing private package may still be open read-only before its first migration.
        let exists = try db.one("SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name='saved_private_documents')") {
            try $0.number(0) == 1
        }
        guard exists else { return [] }
        return try Set(db.query("SELECT id FROM saved_private_documents") { try $0.string(0) })
    }

    func markPrivateDocumentSaved(_ id: String) throws {
        try db.run("INSERT OR IGNORE INTO saved_private_documents VALUES(?)", [id])
    }

    func draftFolder() throws -> DraftFolder? {
        // A read-only search snapshot can predate the draft folder schema.
        guard try db.one("SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name='draft_folder')", [],
                         { try $0.number(0) == 1 }) else { return nil }
        let folder = try db.query("SELECT id,name,parent,deleted,revision,pending FROM draft_folder WHERE slot=1") {
            try DraftFolder(id: $0.string(0), name: $0.string(1), parent: $0.optional(2),
                            deleted: $0.number(3) == 1, revision: $0.number(4), pending: $0.number(5) == 1)
        }.first
        try folder?.validate()
        return folder
    }

    func writeDraftFolder(_ folder: DraftFolder) throws {
        try folder.validate()
        try db.run("INSERT OR REPLACE INTO draft_folder VALUES(1,?,?,?,?,?,?)",
                   [folder.id, folder.name, folder.parent, folder.deleted ? "1" : "0",
                    String(folder.revision), folder.pending ? "1" : "0"])
    }

    func draftLocation(_ id: String) throws -> DraftLocation? {
        try db.query("SELECT parent FROM draft_locations WHERE id=?", [id]) {
            try DraftLocation(parent: $0.optional(0))
        }.first
    }

    func setDraftParent(_ id: String, parent: String?) throws {
        guard let folder = try draftFolder() else { throw WorkspaceStoreError.invalidEntry }
        // After deletion an ordinary folder with this ID can still be a real destination.
        if parent == folder.id && !folder.deleted {
            try db.run("DELETE FROM draft_locations WHERE id=?", [id])
        } else {
            try db.run("INSERT OR REPLACE INTO draft_locations VALUES(?,?)", [id, parent])
        }
    }

    func copyDraftParent(from source: String, to destination: String) throws {
        try db.run("INSERT INTO draft_locations SELECT ?,parent FROM draft_locations WHERE id=?", [destination, source])
    }

    func installDraftLocation(_ location: DraftLocation?, for id: String) throws {
        if let location {
            if let parent = location.parent, UUID(uuidString: parent)?.uuidString != parent {
                throw WorkspaceStoreError.invalidEntry
            }
            try db.run("INSERT OR REPLACE INTO draft_locations VALUES(?,?)", [id, location.parent])
        } else {
            try db.run("DELETE FROM draft_locations WHERE id=?", [id])
        }
    }
}
