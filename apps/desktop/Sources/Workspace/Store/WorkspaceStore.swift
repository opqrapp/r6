import Darwin
import Foundation

// A store and its SQLite connection stay on one executor. Autosave owns a separate instance.
final class WorkspaceStore {
    let url: URL
    let id: String
    let name: String
    #if !R6_RELEASE
    // Sample headings are presentation-only. They never become searchable outline rows.
    @MainActor var findExampleTitles: [String: String]?
    #endif
    var privateCopy: WorkspaceStore?
    private let connection: WorkspaceSQL
    private lazy var writer = WorkspaceWriter()
    private var pendingWrite: WorkspaceCommit?
    @MainActor var beforeAutosaveCommit: (@Sendable () throws -> Void)?
    var onSyncQueued: (() -> Void)?
    var lastInsertion: CRDTSpan?

    // Synchronous readers, remote receipts and other local writes must follow the whole commit.
    var db: WorkspaceSQL {
        if let pendingWrite {
            pendingWrite.join()
            self.pendingWrite = nil
        }
        return connection
    }

    @MainActor var hasPendingWrite: Bool { pendingWrite?.running == true }

    @MainActor func waitForPendingWrite() async {
        while let pendingWrite, pendingWrite.running { await pendingWrite.finished() }
    }

    @MainActor func submit(request: WorkspaceSaveRequest) -> WorkspaceCommit {
        let commit = writer.submit(request, url: url, workspace: id, beforeCommit: beforeAutosaveCommit)
        pendingWrite = commit
        return commit
    }

    private static let schema = """
        CREATE TABLE workspace (
            id TEXT PRIMARY KEY, name TEXT NOT NULL, version INTEGER NOT NULL
        ) STRICT;
        CREATE TABLE assets (
            id TEXT PRIMARY KEY, path TEXT NOT NULL UNIQUE, format TEXT NOT NULL,
            size INTEGER NOT NULL CHECK(size >= 0), hash TEXT NOT NULL UNIQUE
        ) STRICT;
        CREATE TABLE entries (
            id TEXT PRIMARY KEY, parent TEXT REFERENCES entries(id), name TEXT NOT NULL,
            kind TEXT NOT NULL CHECK(kind IN ('folder','document','file')),
            revision INTEGER NOT NULL, asset_id TEXT REFERENCES assets(id),
            CHECK((kind='document' AND revision>0) OR (kind!='document' AND revision=0)),
            CHECK((kind='file') = (asset_id IS NOT NULL))
        ) STRICT;
        CREATE UNIQUE INDEX sibling_names ON entries(ifnull(parent,''),name);
        CREATE TABLE rows (
            id TEXT PRIMARY KEY, document_id TEXT NOT NULL REFERENCES entries(id),
            parent_id TEXT, rank TEXT NOT NULL CHECK(\(rankCheck)), content TEXT NOT NULL,
            UNIQUE(document_id,id),
            FOREIGN KEY(document_id,parent_id) REFERENCES rows(document_id,id) DEFERRABLE INITIALLY DEFERRED
        ) STRICT;
        CREATE INDEX row_order ON rows(document_id,parent_id,rank);
        CREATE TABLE row_assets (
            row_id TEXT REFERENCES rows(id) ON DELETE CASCADE,
            asset_id TEXT REFERENCES assets(id), PRIMARY KEY(row_id,asset_id)
        ) STRICT;
        CREATE TABLE row_links (
            row_id TEXT REFERENCES rows(id) ON DELETE CASCADE,
            file_id TEXT REFERENCES entries(id), PRIMARY KEY(row_id,file_id)
        ) STRICT;
        """

    static func packageRoot(at url: URL) throws -> URL {
        try WorktreeProfile.checkWorkspace(url)
        // Foundation preserves /var aliases. SQLite NOFOLLOW needs the physical parent path.
        guard let parent = realpath(url.deletingLastPathComponent().path, nil) else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .ENOENT)
        }
        defer { free(parent) }
        return URL(fileURLWithFileSystemRepresentation: parent, isDirectory: true, relativeTo: nil)
            .appendingPathComponent(url.lastPathComponent, isDirectory: true)
    }

    init(url: URL, create: Bool, readOnly: Bool = false) throws {
        precondition(!create || !readOnly)
        let root = try Self.packageRoot(at: url)
        let assets = root.appendingPathComponent("assets", isDirectory: true)
        let database = root.appendingPathComponent("workspace.sqlite")
        let files = FileManager.default
        if create && mkdir(root.path, 0o700) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        do {
            if create { try files.createDirectory(at: assets, withIntermediateDirectories: false) }
            guard try Self.isDirectory(root), try Self.isDirectory(assets) else { throw WorkspaceStoreError.corrupt }
            let db = try WorkspaceSQL(url: database, create: create, readOnly: readOnly)
            if create {
                let name = root.deletingPathExtension().lastPathComponent
                try db.transaction {
                    try db.execute(Self.schema)
                    try db.run("INSERT INTO workspace VALUES(?,?,4)", [UUID().uuidString, name])
                }
            }
            let (id, name, version) = try db.one("SELECT id,name,version FROM workspace") {
                try ($0.string(0), $0.string(1), $0.number(2))
            }
            guard (1...6).contains(version), UUID(uuidString: id) != nil, !name.isEmpty else {
                throw WorkspaceStoreError.corrupt
            }
            self.url = root
            self.connection = db
            self.id = id
            self.name = name
            // Search snapshots validate the tree inside their own read transaction.
            if readOnly { return }
            _ = try entries()
            if version <= 3 { try migrateRowRanks() }
            try db.execute("CREATE INDEX IF NOT EXISTS link_target ON row_links(file_id)")
            if version != 1 && version != 4 { try db.execute(Self.crdtSchema) }
        } catch {
            if create { try? files.removeItem(at: root) }
            throw error
        }
    }

    static func isDirectory(_ url: URL) throws -> Bool {
        try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory
    }

    func entries(onCycle: WorkspaceStoreError = .corrupt) throws -> [WorkspaceEntry] {
        let result = try db.query("SELECT id,parent,name,kind,revision,asset_id FROM entries ORDER BY rowid") { row in
            guard let kind = WorkspaceEntry.Kind(rawValue: try row.string(3)) else { throw WorkspaceStoreError.corrupt }
            let entry = try WorkspaceEntry(id: row.string(0), parent: row.optional(1), name: row.string(2),
                                           kind: kind, revision: row.number(4), assetID: row.optional(5))
            guard (entry.kind == .file) == (entry.assetID != nil),
                  entry.kind == .document ? entry.revision > 0 : entry.revision == 0 else {
                throw WorkspaceStoreError.corrupt
            }
            return entry
        }
        try Self.validateTree(result, onCycle: onCycle)
        return result
    }

    // Remote previews omit document versions and file contents.
    nonisolated static func validateTree(_ result: [WorkspaceEntry], onCycle: WorkspaceStoreError = .corrupt) throws {
        var folders: [String: WorkspaceEntry] = [:]
        var ids: Set<String> = []
        for entry in result {
            guard UUID(uuidString: entry.id) != nil, ids.insert(entry.id).inserted,
                  Self.validName(entry.name) else {
                throw WorkspaceStoreError.corrupt
            }
            if entry.kind == .folder { folders[entry.id] = entry }
        }
        // A corrupt hierarchy must never reach the outline view. Visit each folder once.
        var checked: Set<String> = []
        for entry in result {
            var path: Set<String> = []
            var parent = entry.parent
            while let id = parent, !checked.contains(id) {
                guard let folder = folders[id] else { throw WorkspaceStoreError.corrupt }
                guard path.insert(id).inserted else { throw onCycle }
                parent = folder.parent
            }
            checked.formUnion(path)
        }
    }

    nonisolated private static func validName(_ name: String) -> Bool {
        // Keep old local entries readable so a user can correct a rejected name.
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name != "." && name != ".." &&
        !name.contains("/") && !name.contains("\\") && name.rangeOfCharacter(from: .controlCharacters) == nil
    }

    static func validateName(_ name: String, parent: String?, excluding id: String? = nil,
                             in entries: [WorkspaceEntry]) throws {
        guard validName(name), !name.hasWorkspaceSeparator else {
            throw WorkspaceIssue("이름에 /, \\ 또는 제어 문자를 쓸 수 없으며 빈 이름, . 과 .. 은 사용할 수 없습니다.")
        }
        let key = name.workspaceNameKey
        if entries.contains(where: { $0.id != id && $0.parent == parent && $0.name.workspaceNameKey == key }) {
            throw WorkspaceIssue("같은 위치에 이 이름을 쓰는 항목이 있습니다. 다른 이름을 입력해 주세요.")
        }
    }

    private func validate(_ id: String?, name: String, parent: String?) throws {
        let all = try entries()
        do { try Self.validateName(name, parent: parent, excluding: id, in: all) }
        catch { throw WorkspaceStoreError.invalidEntry }
        guard id == nil || all.contains(where: { $0.id == id }) else { throw WorkspaceStoreError.invalidEntry }
        var byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        guard Self.allowsParent(parent, for: id, in: byID) else { throw WorkspaceStoreError.invalidEntry }
        // An ordinary folder can also be an ancestor of the author's private draft folder.
        if let id, parent != nil, byID[id]?.kind == .folder,
           let draft = try draftEntries(among: all).first(where: { $0.kind == .folder }) {
            byID[draft.id] = draft
            guard Self.allowsParent(parent, for: id, in: byID) else { throw WorkspaceStoreError.invalidEntry }
        }
    }

    static func allowsParent(_ parent: String?, for id: String?, in byID: [String: WorkspaceEntry]) -> Bool {
        var next = parent
        for _ in byID.indices {
            guard let current = next else { return true }
            guard current != id, let folder = byID[current], folder.kind == .folder else { return false }
            next = folder.parent
        }
        return next == nil
    }

    func create(_ kind: WorkspaceEntry.Kind, name: String, parent: String?,
                rows: [WorkspaceRow]? = nil, assetID: String? = nil) throws -> WorkspaceEntry {
        try localWrite(parent: parent) { edits in
            let item = WorkspaceEntry(id: UUID().uuidString, parent: parent, name: name, kind: kind,
                                      revision: kind == .document ? 1 : 0, assetID: assetID)
            edits.append(try insert(item, rows: rows))
            return item
        }
    }

    func insert(_ item: WorkspaceEntry, rows: [WorkspaceRow]?) throws -> LocalEdit {
        if item.kind == .document, item.parent == nil, try isPrivateRepository, try draftFolder() != nil {
            // The explorer checks sibling names using the logical folder before this insert.
            try Self.validateName(item.name, parent: nil, in: [])
        } else {
            try validate(nil, name: item.name, parent: item.parent)
        }
        guard item.kind == .document || rows == nil, (item.kind == .file) == (item.assetID != nil),
              UUID(uuidString: item.id) != nil else { throw WorkspaceStoreError.invalidEntry }
        if let assetID = item.assetID { _ = try assetURL(assetID) }
        try db.run("INSERT INTO entries(id,parent,name,kind,revision,asset_id) VALUES(?,?,?,?,?,?)",
                   [item.id, item.parent, item.name, item.kind.rawValue, String(item.revision), item.assetID])
        guard item.kind == .document else { return LocalEdit(id: item.id) }
        return try writeRows(item.id, rows: rows ?? [Self.blankRow()])
    }

    func update(_ id: String, name: String, parent: String?) throws {
        try localWrite(parent: parent) { edits in
            try validate(id, name: name, parent: parent)
            let previous = try db.one("SELECT name,parent FROM entries WHERE id=?", [id]) {
                try ($0.string(0), $0.optional(1))
            }
            try db.run("UPDATE entries SET name=?,parent=? WHERE id=? AND (name!=? OR parent IS NOT ?)",
                       [name, parent, id, name, parent])
            if db.changed() { edits.append(LocalEdit(id: id, previousEntry: previous)) }
        }
    }

    func replaceFile(_ id: String, assetID: String) throws {
        try localWrite { edits in
            _ = try assetURL(assetID)
            guard try db.one("SELECT kind FROM entries WHERE id=?", [id], { try $0.string(0) }) == "file" else {
                throw WorkspaceStoreError.invalidEntry
            }
            try db.run("UPDATE entries SET asset_id=? WHERE id=? AND asset_id!=?", [assetID, id, assetID])
            if db.changed() { edits.append(LocalEdit(id: id)) }
        }
    }
}
