import Foundation

extension WorkspaceStore {
    // The tab chooser needs only the first root row, even for a large outline.
    func privateTabHeading(_ document: String) throws -> WorkspaceRow {
        try db.one("""
            SELECT id,content FROM rows WHERE document_id=? AND parent_id IS NULL ORDER BY rank LIMIT 1
            """, [document]) { record in
            let content = try Self.decodeContent(record.string(1), using: JSONDecoder())
            return try WorkspaceRow(id: record.string(0), depth: 0, content: content)
        }
    }
}
