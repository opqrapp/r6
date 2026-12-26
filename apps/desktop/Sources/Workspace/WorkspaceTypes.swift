import Foundation

struct WorkspaceEntry: Equatable {
    enum Kind: String { case folder, document, file }
    let id: String
    let parent: String?
    let name: String
    let kind: Kind
    var revision: Int64 = 0
    var assetID: String? = nil
}

struct WorkspacePart: Codable, Equatable {
    enum Kind: String, Codable { case text, file, image, audio, link, style }
    let type: Kind
    var style: RowStyle? = nil
    var language: String? = nil
    var text: String? = nil
    var assetID: String? = nil
    var fileID: String? = nil
    var name: String? = nil
    var width: Int? = nil
    var caption: String? = nil

    enum CodingKeys: String, CodingKey {
        case type, style, language, text, name, width, caption
        case assetID = "asset_id"
        case fileID = "file_id"
    }

    // The first part may carry a non-default row style. A distinct kind makes
    // older clients reject the row instead of silently dropping its formatting.
    func validatedStyle() throws -> RowStyle {
        guard let style, style != .normal,
              language == nil || (style == .code && language?.isCodeLanguageID == true),
              self == WorkspacePart(type: .style, style: style, language: language) else {
            throw WorkspaceStoreError.invalidRows
        }
        return style
    }
}

struct WorkspaceRow: Equatable {
    var id: String = UUID().uuidString
    var depth: Int
    var content: [WorkspacePart]
}

extension WorkspaceRow {
    init(id: String = UUID().uuidString, row: Row, parts: [WorkspacePart]) {
        self.init(id: id, depth: row.depth, content: parts)
        if row.style != .normal {
            content.insert(.init(type: .style, style: row.style, language: row.language), at: 0)
        }
    }
}

struct WorkspaceSnapshot {
    let revision: Int64
    let rows: [WorkspaceRow]
}

enum WorkspaceAction {
    case newDocument, newFolder, addFile, importOutline
    case open, rename, move, replaceFile, attach, link
}

struct WorkspaceIssue: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
