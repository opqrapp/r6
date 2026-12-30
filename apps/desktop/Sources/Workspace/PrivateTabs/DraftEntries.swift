import Foundation

extension WorkspaceStore {
    func explorerEntries() throws -> [WorkspaceEntry] {
        let ordinary = try entries()
        return try ordinary + personalDocuments(among: ordinary)
    }

    var isDraftWorkspace: Bool {
        get throws { try existingPrivateTabStore()?.draftFolder() != nil }
    }

    func prepareDraftFolder() throws {
        let privateStore = try privateTabStore()
        try privateStore.db.transaction {
            guard try privateStore.draftFolder() == nil else { return }
            try privateStore.writeDraftFolder(newDraftFolder(among: entries(), revision: 0))
        }
    }

    private func newDraftFolder(among ordinary: [WorkspaceEntry], revision: Int64) -> DraftFolder {
        let roots = Set(ordinary.lazy.filter { $0.parent == nil }.map { $0.name.workspaceNameKey })
        return DraftFolder(id: UUID().uuidString, name: Self.availableName("초안", excluding: roots),
                           parent: nil, deleted: false, revision: revision, pending: true)
    }

    // A new device may create a draft before it first hears that another device removed the folder.
    // A plain reopen must keep that deletion. Only a never-sent child needs a fresh folder.
    func acceptDraftFolder(_ remote: DraftFolder, replacing current: DraftFolder) throws -> Bool {
        let personal = try privateTabStore()
        return try personal.db.transaction {
            guard var latest = try personal.draftFolder() else { throw WorkspaceStoreError.conflict }
            guard latest.revision == current.revision else { return false }
            if remote.deleted && !latest.deleted, try personal.hasNewDraftChild() {
                try personal.writeDraftFolder(newDraftFolder(among: entries(), revision: remote.revision))
            } else if latest != current && remote.id == latest.id && !remote.deleted {
                // An edit made while uploading the previous folder state still needs to be sent.
                latest.revision = remote.revision
                try personal.writeDraftFolder(latest)
            } else {
                try personal.writeDraftFolder(remote)
            }
            return true
        }
    }

    private func hasNewDraftChild() throws -> Bool {
        try db.one("""
            SELECT EXISTS(SELECT 1 FROM entries e LEFT JOIN draft_locations l ON e.id=l.id
            LEFT JOIN private_versions v ON v.id=e.id
            WHERE e.kind='document' AND l.id IS NULL AND v.id IS NULL)
            """) { try $0.number(0) == 1 }
    }

    // The first ordinary child and its public parent commit together. The author's own
    // folder name, location and private documents must stay in the private store.
    func ensureDraftParent(_ parent: String?) throws -> LocalEdit? {
        guard let parent, try db.one("SELECT EXISTS(SELECT 1 FROM entries WHERE id=?)", [parent],
                                     { try $0.number(0) == 0 }) else { return nil }
        let ordinary = try entries()
        guard try !Self.hasDocumentScope(db),
              try draftEntries(among: ordinary).contains(where: { $0.id == parent && $0.kind == .folder }) else {
            throw WorkspaceStoreError.invalidEntry
        }
        let roots = Set(ordinary.lazy.filter { $0.parent == nil }.map { $0.name.workspaceNameKey })
        let folder = WorkspaceEntry(id: parent, parent: nil, name: Self.availableName("초안", excluding: roots),
                                    kind: .folder)
        return try insert(folder, rows: nil)
    }

    // Two devices may independently add the same ordinary parent while offline. Adopt the
    // server's version only when the entire pending creation matches apart from its operation ID.
    func acceptMatchingDraftParent(_ remote: SyncOperation) throws -> Bool {
        guard !remote.seed, remote.changes.count == 1, let change = remote.changes.first,
              change.kind == "folder", change.base == nil, change.parent == nil,
              let local = try syncVersion(change.id),
              let payload = try db.query("SELECT payload FROM sync_outbox WHERE operation=?", [local], {
                  try $0.string(0)
              }).first,
              try existingPrivateTabStore()?.draftFolder()?.id == change.id else { return false }
        var expected = remote
        expected.operation = local
        guard try SyncOperation.decode(payload) == expected else { return false }
        try db.run("DELETE FROM sync_outbox WHERE operation=?", [local])
        guard db.changed() else { throw WorkspaceStoreError.corrupt }
        try setSyncVersion(change.id, remote.operation)
        return true
    }

    static func mergingDrafts(_ drafts: [WorkspaceEntry], into ordinary: [WorkspaceEntry]) -> [WorkspaceEntry] {
        guard !drafts.isEmpty else { return ordinary }
        guard let folder = drafts.first(where: { $0.kind == .folder }) else { return ordinary + drafts }
        return ordinary.filter { $0.id != folder.id } + drafts
    }

    /// Only the author's explorer sees these entries. Never enqueue them in the ordinary workspace log.
    func draftEntries(among ordinary: [WorkspaceEntry]) throws -> [WorkspaceEntry] {
        guard let privateStore = try existingPrivateTabStore(), let folder = try privateStore.draftFolder() else {
            return []
        }
        let ids = Set(ordinary.map(\.id))
        let folders = Dictionary(uniqueKeysWithValues: ordinary.lazy.filter { $0.kind == .folder }.map { ($0.id, $0) })
        let locations = try privateStore.db.query("SELECT id,parent FROM draft_locations") {
            try ($0.string(0), DraftLocation(parent: $0.optional(1)))
        }
        let saved = try privateStore.savedDocumentIDs()
        let placed = Dictionary(uniqueKeysWithValues: locations)
        let documents = try privateStore.entries()
        let showFolder = !folder.deleted && (!ids.contains(folder.id) || folders[folder.id] != nil)
            && !documents.contains { $0.id == folder.id }
        var names = [String?: Set<String>]()
        for item in ordinary where !showFolder || item.id != folder.id {
            names[item.parent, default: []].insert(item.name.workspaceNameKey)
        }
        var result = [WorkspaceEntry]()
        func append(_ id: String, _ kind: WorkspaceEntry.Kind, _ name: String, parent: String?, revision: Int64) {
            let title = Self.availableName(name, excluding: names[parent] ?? [])
            names[parent, default: []].insert(title.workspaceNameKey)
            result.append(WorkspaceEntry(id: id, parent: parent, name: title, kind: kind,
                                         revision: revision, visibility: saved.contains(id) ? .personal : .draft))
        }
        if showFolder {
            // A peer may have moved the author's chosen parent under the public folder.
            let valid = Self.allowsParent(folder.parent, for: folder.id, in: folders)
            append(folder.id, .folder, folder.name, parent: valid ? folder.parent : nil, revision: 0)
        }
        for item in documents where !ids.contains(item.id) {
            let parent: String?
            if let location = placed[item.id] {
                parent = location.parent.flatMap { folders[$0]?.id }
            } else {
                parent = showFolder ? folder.id : nil
            }
            append(item.id, .document, item.name, parent: parent, revision: item.revision)
        }
        return result
    }

    func createDraft(name: String, parent: String?, rows: [WorkspaceRow]? = nil,
                     saved: Bool = false, recreateFolder: Bool = false) throws -> WorkspaceEntry {
        let privateStore = try privateTabStore()
        let ordinary = try entries()
        return try privateStore.db.transaction {
            let legacyFolder = try privateStore.draftFolder()
            guard saved || legacyFolder != nil, name.utf8.count <= 1024 else {
                throw WorkspaceStoreError.invalidEntry
            }
            guard try privateStore.entries().count < Self.maxPrivateTabs else {
                throw WorkspaceIssue("사용하지 않는 탭을 닫고 다시 시도하세요.")
            }
            var destination = parent
            if recreateFolder, var folder = legacyFolder, folder.deleted && parent == folder.id {
                let visible = try Self.mergingDrafts(draftEntries(among: ordinary), into: ordinary)
                folder = newDraftFolder(among: visible, revision: folder.revision)
                try privateStore.writeDraftFolder(folder)
                destination = folder.id
            }
            let all = try saved ? explorerEntries() : Self.mergingDrafts(draftEntries(among: ordinary), into: ordinary)
            try checkDraftDestination(name: name, parent: destination, excluding: nil, in: all)
            let id = UUID().uuidString
            let item = WorkspaceEntry(id: id, parent: nil, name: name, kind: .document, revision: 1)
            _ = try privateStore.insert(item, rows: rows)
            try privateStore.setDraftParent(id, parent: destination)
            if saved { try privateStore.markPrivateDocumentSaved(id) }
            return WorkspaceEntry(id: id, parent: destination, name: name, kind: .document,
                                  revision: 1, visibility: saved ? .personal : .draft)
        }
    }

    // Saving keeps the same private rows, location and grants. Only close behavior changes.
    @discardableResult
    func saveDraft(_ id: String, revision: Int64) throws -> Int64 {
        let personal = try privateTabStore()
        return try personal.db.transaction {
            guard try personal.draftFolder() != nil, try personal.privateRevision(id) == revision else {
                throw WorkspaceStoreError.conflict
            }
            if try personal.savedDocumentIDs().contains(id) { return revision }
            try personal.markPrivateDocumentSaved(id)
            return try personal.advance(id, revision)
        }
    }

    @discardableResult
    func updateDraft(_ id: String, name: String, parent: String?) throws -> Int64? {
        let privateStore = try privateTabStore()
        let ordinary = try entries()
        return try privateStore.db.transaction {
            let saved = try privateStore.savedDocumentIDs().contains(id)
            let drafts = try saved ? personalDocuments(among: ordinary) : draftEntries(among: ordinary)
            guard let item = drafts.first(where: { $0.id == id }) else {
                throw WorkspaceStoreError.invalidEntry
            }
            let visible = Self.mergingDrafts(drafts, into: ordinary)
            try checkDraftDestination(name: name, parent: parent, excluding: id, in: visible)
            guard item.name != name || item.parent != parent else {
                return item.kind == .document ? item.revision : nil
            }
            if item.kind == .folder, var folder = try privateStore.draftFolder(), id == folder.id {
                folder.name = name
                folder.parent = parent
                folder.pending = true
                try privateStore.writeDraftFolder(folder)
                return nil
            } else {
                try privateStore.db.run("UPDATE entries SET name=? WHERE id=?", [name, id])
                try privateStore.setDraftParent(id, parent: parent)
                return try privateStore.advance(id, item.revision)
            }
        }
    }

    private func checkDraftDestination(name: String, parent: String?, excluding id: String?,
                                       in all: [WorkspaceEntry]) throws {
        guard name.utf8.count <= 1024 else { throw WorkspaceStoreError.invalidEntry }
        if let parent {
            let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
            guard Self.allowsParent(parent, for: id, in: byID) else { throw WorkspaceStoreError.invalidEntry }
        }
        try Self.validateName(name, parent: parent, excluding: id, in: all)
    }

    /// Called on the private store after confirming the exact children in this same transaction.
    func markDraftFolderDeleted(_ id: String) throws {
        guard var folder = try draftFolder(), !folder.deleted, folder.id == id,
              try db.one("""
                SELECT NOT EXISTS(SELECT 1 FROM entries e LEFT JOIN draft_locations l ON e.id=l.id
                WHERE e.kind='document' AND (l.id IS NULL OR l.parent=?))
                """, [id], { try $0.number(0) == 1 }) else { throw WorkspaceStoreError.conflict }
        folder.deleted = true
        folder.pending = true
        try writeDraftFolder(folder)
    }
}
