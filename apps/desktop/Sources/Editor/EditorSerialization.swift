import Foundation

extension OutlineEditor {
    func workspaceExport() throws -> WorkspaceContent.Export {
        guard let workspace else { throw CocoaError(.fileWriteUnknown) }
        endTypingGroup()
        return workspace.export
    }

    func workspaceRows(at indices: IndexSet? = nil) throws -> [WorkspaceRow] {
        let workspace = try workspaceExport()
        guard let indices else { return try workspace.rows(outline.rows) }
        guard let last = indices.last, outline.rows.indices.contains(last) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return try workspace.rows(indices.map { outline.rows[$0] })
    }

    func fileData() throws -> Data {
        guard workspace == nil else { throw CocoaError(.fileWriteUnknown) }
        // An edit after a save must register a new change with NSDocument.
        endTypingGroup()
        return try outline.data()
    }

    func verifySaved(_ data: Data) throws {
        let copy = try Outline(data: data)
        guard outline.rows.elementsEqual(copy.rows, by: {
            $0.id == $1.id && $0.depth == $1.depth && $0.style == $1.style && $0.language == $1.language
                && $0.runs == $1.runs && $0.text.utf8.elementsEqual($1.text.utf8)
        }) else { throw CocoaError(.fileWriteUnknown) }
    }
}
