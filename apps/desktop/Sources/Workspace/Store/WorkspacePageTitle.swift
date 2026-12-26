import Foundation

extension WorkspaceStore {
    // A link stores the target ID, never a copy of a private document's current title.
    // Only documents targeted by a page link take their name from their first root.
    @discardableResult
    func updatePageTitle(_ edit: inout LocalEdit) throws -> String? {
        guard try db.one("SELECT EXISTS(SELECT 1 FROM row_links WHERE file_id=?)", [edit.id],
                         { try $0.number(0) == 1 }) else { return nil }
        let first = try db.one("""
            SELECT id FROM rows WHERE document_id=? AND parent_id IS NULL ORDER BY rank LIMIT 1
            """, [edit.id]) { try $0.string(0) }
        let parts: [WorkspacePart]
        if let row = edit.rows.first(where: { $0.id == first }) {
            parts = row.content
        } else {
            guard edit.layoutChanged || !edit.removed.isEmpty else { return nil }
            guard let header = try branchHeader(first) else { throw WorkspaceStoreError.corrupt }
            parts = header.row.content
        }
        let base = Self.pageTitle(parts)
        let previous = try db.one("SELECT name,parent FROM entries WHERE id=?", [edit.id]) {
            try ($0.string(0), $0.optional(1))
        }
        guard previous.0 != base else { return nil }
        let siblings = try db.query("SELECT name FROM entries WHERE parent IS ? AND id!=?",
                                    [previous.1, edit.id]) { try $0.string(0).workspaceNameKey }
        let title = Self.availableName(base, excluding: Set(siblings))
        guard previous.0 != title else { return nil }
        try db.run("UPDATE entries SET name=? WHERE id=?", [title, edit.id])
        edit.previousEntry = previous
        return title
    }

    static func availableName(_ base: String, excluding names: Set<String>) -> String {
        let key = base.workspaceNameKey
        if !names.contains(key) { return base }
        var index = 2
        while names.contains("\(key) \(index)") { index += 1 }
        return "\(base) \(index)"
    }

    private static func pageTitle(_ parts: [WorkspacePart]) -> String {
        // Bound the name copied into each future sync operation, even for a whole code block.
        let text = parts.lazy.compactMap(\.text).joined().prefix(255).prefix { !$0.isNewline }
        var title = ""
        for scalar in String(text).unicodeScalars {
            switch scalar {
            case "/": title.append("／")
            case "\\": title.append("＼")
            case _ where CharacterSet.controlCharacters.contains(scalar): title.append(" ")
            default: title.unicodeScalars.append(scalar)
            }
        }
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty || title == "." || title == ".." ? "제목 없음" : title
    }
}
