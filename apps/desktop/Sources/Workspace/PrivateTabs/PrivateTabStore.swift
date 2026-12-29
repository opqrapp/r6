import CryptoKit
import Foundation

extension WorkspaceStore {
    static let maxPrivateTabs = 256

    // A copied/exported workspace must not carry a second user's unsettled documents.
    private func privateTabURL() throws -> URL {
        let binding = try Self.readBinding(db)
        let scope = [id, binding?.server ?? "", binding?.account?.userID ?? "", binding?.workspace ?? ""]
        let digest = SHA256.hash(data: try JSONEncoder().encode(scope)).map { String(format: "%02x", $0) }.joined()
        return url.deletingLastPathComponent().appending(component: ".private-" + digest, directoryHint: .isDirectory)
    }

    func existingPrivateTabStore() throws -> WorkspaceStore? {
        let path = try privateTabURL()
        if let privateCopy, privateCopy.url == path { return privateCopy }
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        let other = try WorkspaceStore(url: path, create: false, readOnly: true)
        guard try Self.readBinding(other.db) == nil else { throw WorkspaceStoreError.corrupt }
        return other
    }

    func privateTabStore() throws -> WorkspaceStore {
        let path = try privateTabURL()
        if let privateCopy, privateCopy.url == path { return privateCopy }
        let other = try WorkspaceStore(url: path, create: !FileManager.default.fileExists(atPath: path.path))
        guard try Self.readBinding(other.db) == nil else { throw WorkspaceStoreError.corrupt }
        _ = try other.privateTabClient()
        try other.installDraftSchema()
        privateCopy = other
        return other
    }

    var isPrivateRepository: Bool {
        get throws {
            try db.one("SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name='private_client')") {
                try $0.number(0) == 1
            }
        }
    }

    func removePrivateTab(_ id: String) throws {
        try db.transaction { try deletePrivateRows(id) }
    }

    func deletePrivateRows(_ id: String) throws {
        guard try isPrivateRepository, try Self.readBinding(db) == nil else {
            throw WorkspaceStoreError.invalidEntry
        }
        try CommentStore(self).removeDraftComments(id)
        try db.run("DELETE FROM rows WHERE document_id=?", [id])
        try db.run("DELETE FROM entries WHERE id=? AND kind='document'", [id])
    }

    func newPrivateTab() throws -> WorkspaceEntry {
        let personal = try privateTabStore()
        let entries = try personal.entries()
        guard entries.count < Self.maxPrivateTabs else { throw WorkspaceIssue("사용하지 않는 탭을 닫고 다시 시도하세요.") }
        let folder = try personal.draftFolder()
        var names = Set(entries.map { $0.name.workspaceNameKey })
        if let folder, !folder.deleted {
            let children = try self.entries().filter { $0.parent == folder.id }
            names.formUnion(children.map { $0.name.workspaceNameKey })
        }
        guard let number = (1...(names.count + 1)).first(where: { !names.contains("제목 없음 \($0)".workspaceNameKey) }) else {
            throw WorkspaceStoreError.invalidEntry
        }
        let name = "제목 없음 \(number)"
        guard let folder else {
            return try personal.create(.document, name: name, parent: nil)
        }
        return try createDraft(name: name, parent: folder.id, recreateFolder: folder.deleted)
    }

    // Preserve the document and row identities so panes, selection and undo remain valid.
    func promotePrivateTab(_ id: String, revision: Int64, name: String, tracking assets: Set<String>) throws
        -> [String: String] {
        let personal = try privateTabStore()
        // Only legacy temporary tabs can be explicitly saved to a shared root.
        guard try personal.draftFolder() == nil else { throw WorkspaceStoreError.invalidEntry }
        let snapshot = try personal.load(id)
        guard snapshot.revision == revision else { throw WorkspaceStoreError.conflict }
        let entry = WorkspaceEntry(id: id, parent: nil, name: name, kind: .document, revision: 1)
        var installed = [URL]()
        let files = FileManager.default
        do {
            return try localWrite { edits in
                guard try !Self.hasDocumentScope(db) else { throw WorkspaceStoreError.invalidEntry }
                try Self.validateName(name, parent: nil, in: entries())
                var mapping = [String: String]()
                let used = Set(snapshot.rows.flatMap { $0.content.compactMap(\.assetID) })
                for key in used.union(assets) {
                    mapping[key] = try copyTabAsset(key, from: personal, installed: &installed)
                }
                var rows = snapshot.rows
                for index in rows.indices {
                    rows[index].content = rows[index].content.map { $0.remappingAsset(mapping) }
                }
                edits.append(try insert(entry, rows: rows))
                return mapping
            }
        } catch {
            for url in installed { try? files.removeItem(at: url) }
            throw error
        }
    }
}

extension WorkspacePart {
    func remappingAsset(_ ids: [String: String]) -> WorkspacePart {
        guard let assetID, let next = ids[assetID] else { return self }
        var part = self
        part.assetID = next
        return part
    }
}
