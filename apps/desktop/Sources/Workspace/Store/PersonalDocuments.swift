import Foundation

extension WorkspaceStore {
    // Keep IDs, rows, grants, comments and assets in the author's existing package.
    // One revision bump asks the private sync worker to publish the saved marker
    // to old clients too. Never create a private package merely to run migration.
    func keepLegacyPersonalDocuments() throws {
        guard try !Self.hasDocumentScope(db), try existingPrivateTabStore() != nil else { return }
        let personal = try privateTabStore()
        try personal.db.transaction {
            let saved = try personal.savedDocumentIDs()
            for document in try personal.entries() where document.kind == .document && !saved.contains(document.id) {
                try personal.markPrivateDocumentSaved(document.id)
                _ = try personal.advance(document.id, document.revision)
            }
        }
    }

    // Read-only previews can precede migration. A former virtual folder is not
    // a shared folder. Retain explicit placements and any real folder with its ID.
    func personalDocuments(among ordinary: [WorkspaceEntry]) throws -> [WorkspaceEntry] {
        guard let personal = try existingPrivateTabStore(), try !Self.hasDocumentScope(db) else { return [] }
        let documents = try personal.entries()
        guard !documents.isEmpty else { return [] }
        let ids = Set(ordinary.map(\.id))
        let folders = Set(ordinary.lazy.filter { $0.kind == .folder }.map(\.id))
        let folder = try personal.draftFolder()
        let fallback = folder.flatMap { item in
            item.deleted ? nil : (folders.contains(item.id) ? item.id : item.parent)
        }
        var locations = [String: DraftLocation]()
        if try personal.db.one("SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE name='draft_locations')", [],
                               { try $0.number(0) == 1 }) {
            locations = try Dictionary(uniqueKeysWithValues: personal.db.query("SELECT id,parent FROM draft_locations") {
                try ($0.string(0), DraftLocation(parent: $0.optional(1)))
            })
        }
        var names = [String?: Set<String>]()
        for item in ordinary { names[item.parent, default: []].insert(item.name.workspaceNameKey) }
        var result = [WorkspaceEntry]()
        for item in documents where item.kind == .document && !ids.contains(item.id) {
            let parent = (locations[item.id] ?? DraftLocation(parent: fallback)).parent.flatMap {
                folders.contains($0) ? $0 : nil
            }
            let name = Self.availableName(item.name, excluding: names[parent] ?? [])
            names[parent, default: []].insert(name.workspaceNameKey)
            result.append(WorkspaceEntry(id: item.id, parent: parent, name: name, kind: .document,
                                         revision: item.revision, visibility: .personal))
        }
        return result
    }
}
