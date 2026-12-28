import Foundation

extension WorkspaceStore {
    // Resolve the folder and its first available number in the same write as the new entry.
    func createTabDocument(beside source: WorkspaceEntry) throws -> WorkspaceEntry {
        try localWrite { edits in
            guard try !Self.hasDocumentScope(db) else { throw AccountError.rejected(403) }
            let siblings = try db.query("SELECT id,kind,name FROM entries WHERE parent IS ?", [source.parent]) {
                try (id: $0.string(0), kind: $0.string(1), name: $0.string(2).workspaceNameKey)
            }
            guard siblings.contains(where: { $0.id == source.id && $0.kind == WorkspaceEntry.Kind.document.rawValue }) else {
                throw WorkspaceIssue("마지막에 연 문서의 위치가 바뀌었습니다. 해당 문서를 다시 열어 주세요.")
            }
            let names = Set(siblings.lazy.map(\.name))
            var number = 1
            while names.contains("제목 없음 - \(number)") {
                assert(number <= names.count)
                number += 1
            }
            let entry = WorkspaceEntry(id: UUID().uuidString, parent: source.parent,
                                       name: "제목 없음 - \(number)", kind: .document, revision: 1)
            edits.append(try insert(entry, rows: nil))
            return entry
        }
    }
}
