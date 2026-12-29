import Foundation

extension WorkspaceStore {
    /// Expand before confirmation so a folder never implicitly exports private documents.
    func transferSelection(_ selected: [WorkspaceEntry]) throws -> [WorkspaceEntry] {
        guard !selected.isEmpty, try !Self.hasDocumentScope(db), try !isPrivateRepository else {
            throw WorkspaceStoreError.invalidEntry
        }
        let entries = try explorerEntries()
        let index = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        let children = Dictionary(grouping: entries, by: \.parent)
        var seen = Set<String>()
        for item in selected {
            guard seen.insert(item.id).inserted, index[item.id] == item else {
                throw WorkspaceStoreError.conflict
            }
            guard !item.isDraft else { throw WorkspaceIssue("초안을 저장한 뒤 다시 선택하세요.") }
        }
        var result = selected
        var folders = selected.filter { $0.kind == .folder }
        while let folder = folders.popLast() {
            for child in children[folder.id] ?? [] where seen.insert(child.id).inserted {
                guard !child.isPrivateEntry else {
                    throw WorkspaceIssue("개인 문서나 초안이 들어 있는 폴더입니다. 옮길 항목을 직접 선택하세요.")
                }
                result.append(child)
                if child.kind == .folder { folders.append(child) }
            }
        }
        guard result.count <= SyncOperation.maxEntries else { throw SyncFailure.size }
        return result
    }

    func transferLinks(_ selected: [WorkspaceEntry]) throws -> [String: [WorkspaceEntry]] {
        let items = try transferSelection(selected)
        let ids = Set(items.map(\.id))
        let entries = try explorerEntries()
        let index = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        var links = [String: [WorkspaceEntry]]()
        for document in items where document.kind == .document {
            let targets: [String]
            if document.isPrivateEntry {
                // Private documents do not have a row_links index in the shared store.
                let rows = try privateTabStore().snapshot(document.id).rows
                targets = Array(Set(rows.flatMap { $0.content.compactMap(\.fileID) }))
            } else {
                targets = try db.query("""
                    SELECT DISTINCT l.file_id FROM row_links l JOIN rows r ON r.id=l.row_id
                    WHERE r.document_id=?
                    """, [document.id]) { try $0.string(0) }
            }
            let missing = targets.compactMap { ids.contains($0) ? nil : index[$0] }
            if !missing.isEmpty { links[document.id] = missing.sorted { $0.name < $1.name } }
        }
        return links
    }

    func checkTransferRemoval(_ items: [WorkspaceEntry]) throws {
        let ids = Set(items.map(\.id))
        for item in items {
            let source = try item.isPrivateEntry ? privateTabStore() : self
            if item.kind == .document, try !CommentStore(source).threads(documentID: item.id).isEmpty {
                throw WorkspaceIssue("‘\(item.name)’에 댓글이 남아 있습니다. 원본을 유지하려면 복사하세요.")
            }
            guard !item.isPrivateEntry else { continue }
            let links = try db.query("""
                SELECT DISTINCT r.document_id FROM row_links l JOIN rows r ON r.id=l.row_id
                WHERE l.file_id=?
                """, [item.id]) { try $0.string(0) }
            if links.contains(where: { !ids.contains($0) }) {
                throw WorkspaceIssue("다른 문서에서 ‘\(item.name)’을 연결하고 있습니다. 함께 선택하거나 복사하세요.")
            }
        }
        if let personal = try existingPrivateTabStore() {
            let links = try personal.db.query("""
                SELECT DISTINCT r.document_id, p.value ->> '$.file_id'
                FROM rows r, json_each(r.content) p WHERE p.value ->> '$.type'='link'
                """) { try ($0.string(0), $0.string(1)) }
            if links.contains(where: { !ids.contains($0.0) && ids.contains($0.1) }) {
                throw WorkspaceIssue("개인 문서에서 연결한 항목입니다. 함께 선택하거나 복사하세요.")
            }
        }
    }
}
