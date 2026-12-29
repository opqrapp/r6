import Foundation

extension WorkspaceStore {
    /// The caller passes the exact expanded list shown in the confirmation.
    func transferEntries(_ selected: [WorkspaceEntry], to target: WorkspaceStore, parent: String?,
                         names: [String: String] = [:], move: Bool) throws -> [String: String] {
        guard id != target.id, url != target.url, !selected.isEmpty else {
            throw WorkspaceStoreError.invalidEntry
        }
        // Join pending autosaves before acquiring locks from the destination connection.
        _ = db
        let personal = try selected.contains(where: \.isPrivateEntry) ? privateTabStore() : nil
        _ = personal?.db
        var installed = [URL]()
        do {
            return try target.withTransferSources(self, personal: personal, move: move) {
                let sourceBinding = try Self.readBinding(db)
                let targetBinding = try Self.readBinding(target.db)
                guard try syncBinding() == nil, try target.syncBinding() == nil,
                      sourceBinding?.server == targetBinding?.server,
                      sourceBinding?.account?.userID == targetBinding?.account?.userID,
                      sourceBinding == nil || sourceBinding?.workspace != targetBinding?.workspace,
                      try !target.isPrivateRepository, try !Self.hasDocumentScope(target.db),
                      try transferSelection(selected) == selected else { throw WorkspaceStoreError.conflict }
                if move { try checkTransferRemoval(selected) }
                let ids = try target.insertTransferred(selected, from: self, parent: parent, names: names,
                                                       installed: &installed)
                if move { try target.removeTransferSources(selected) }
                return ids
            }
        } catch {
            for url in installed { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    // Local packages use rollback journals. ATTACH makes both source removals and the
    // destination insert part of one SQLite commit, including saved private documents.
    private func withTransferSources<T>(_ source: WorkspaceStore, personal: WorkspaceStore?, move: Bool,
                                        _ operation: () throws -> T) throws -> T {
        let original = source.url.appending(component: "workspace.sqlite")
        try AppStorage.rejectLinks(original)
        try db.run("ATTACH DATABASE ? AS origin", [original.path])
        defer { try? db.execute("DETACH DATABASE origin") }
        if let personal {
            let file = personal.url.appending(component: "workspace.sqlite")
            try AppStorage.rejectLinks(file)
            try db.run("ATTACH DATABASE ? AS personal", [file.path])
        }
        defer { if personal != nil { try? db.execute("DETACH DATABASE personal") } }
        return try db.transaction {
            guard try db.one("SELECT id FROM origin.workspace", [], { try $0.string(0) }) == source.id else {
                throw WorkspaceStoreError.conflict
            }
            var modes = ["PRAGMA main.journal_mode", "PRAGMA origin.journal_mode"]
            if let personal {
                guard try db.one("SELECT id FROM personal.workspace", [], { try $0.string(0) }) == personal.id else {
                    throw WorkspaceStoreError.conflict
                }
                modes.append("PRAGMA personal.journal_mode")
            }
            for pragma in modes where move {
                let mode = try db.one(pragma) { try $0.string(0) }
                guard ["delete", "truncate", "persist"].contains(mode) else {
                    throw WorkspaceIssue("이 저장 방식에서는 여러 워크스페이스의 변경을 한 번에 저장할 수 없습니다.")
                }
            }
            return try operation()
        }
    }

    private func insertTransferred(_ selected: [WorkspaceEntry], from source: WorkspaceStore,
                                   parent: String?, names: [String: String],
                                   installed: inout [URL]) throws -> [String: String] {
        let existing = try explorerEntries()
        if let parent {
            guard existing.contains(where: { $0.id == parent && $0.kind == .folder && !$0.isPrivateEntry }) else {
                throw WorkspaceStoreError.invalidEntry
            }
        }
        let ids = Dictionary(uniqueKeysWithValues: selected.map { ($0.id, UUID().uuidString) })
        let titles = Dictionary(uniqueKeysWithValues: try source.explorerEntries().map { ($0.id, $0.name) })
        var assets = [URL: [String: String]]()
        func copied(_ id: String, in repository: WorkspaceStore) throws -> String {
            if let copy = assets[repository.url]?[id] { return copy }
            let copy = try copyTabAsset(id, from: repository, installed: &installed)
            assets[repository.url, default: [:]][id] = copy
            return copy
        }

        // Install every entry before resolving links, including cycles and forward references.
        try db.execute("PRAGMA defer_foreign_keys=ON")
        var occupied = [String?: Set<String>]()
        for item in existing { occupied[item.parent, default: []].insert(item.name.workspaceNameKey) }
        for item in selected {
            guard let id = ids[item.id] else { throw WorkspaceStoreError.invalidEntry }
            let name = names[item.id] ?? item.name
            let folder = item.parent.flatMap { ids[$0] } ?? parent
            try Self.validateName(name, parent: folder, in: [])
            guard occupied[folder, default: []].insert(name.workspaceNameKey).inserted else {
                throw WorkspaceIssue("‘\(name)’ 이름을 이미 사용하고 있습니다. 다른 이름을 입력하세요.")
            }
            let asset = try item.assetID.map { try copied($0, in: source) }
            try db.run("INSERT INTO entries(id,parent,name,kind,revision,asset_id) VALUES(?,?,?,?,?,?)",
                       [id, folder, name, item.kind.rawValue, item.kind == .document ? "1" : "0", asset])
        }
        for item in selected where item.kind == .document {
            guard let id = ids[item.id] else { throw WorkspaceStoreError.invalidEntry }
            let repository = try item.isPrivateEntry ? source.privateTabStore() : source
            let rows = try repository.snapshot(item.id).rows.map { row in
                let content = try row.content.map { part -> WorkspacePart in
                    var part = part
                    if let reference = part.fileID {
                        guard let mapped = ids[reference] else {
                            return WorkspacePart(type: .text, text: titles[reference] ?? part.name ?? "새 페이지")
                        }
                        part.fileID = mapped
                    }
                    if let asset = part.assetID { part.assetID = try copied(asset, in: repository) }
                    return part
                }
                return WorkspaceRow(depth: row.depth, content: content)
            }
            _ = try writeRows(id, rows: rows)
        }
        return ids
    }

    private func removeTransferSources(_ selected: [WorkspaceEntry]) throws {
        for item in selected {
            if item.isPrivateEntry {
                try db.run("DELETE FROM personal.rows WHERE document_id=?", [item.id])
                try db.run("DELETE FROM personal.private_versions WHERE id=?", [item.id])
                try db.run("DELETE FROM personal.entries WHERE id=? AND revision=?", [item.id, String(item.revision)])
            } else {
                try db.run("DELETE FROM origin.rows WHERE document_id=?", [item.id])
                try db.run("DELETE FROM origin.entries WHERE id=? AND revision=?", [item.id, String(item.revision)])
            }
            guard db.changed() else { throw WorkspaceStoreError.conflict }
        }
    }
}
