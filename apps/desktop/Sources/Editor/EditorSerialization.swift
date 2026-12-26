import Foundation

extension OutlineEditor {
    func workspaceRows() throws -> [WorkspaceRow] {
        guard let workspace else { throw CocoaError(.fileWriteUnknown) }
        endTypingGroup()
        return try workspace.rows(outline.rows)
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
                && $0.text.utf8.elementsEqual($1.text.utf8)
        }) else { throw CocoaError(.fileWriteUnknown) }
    }
}
