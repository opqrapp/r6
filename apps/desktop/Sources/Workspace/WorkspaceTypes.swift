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
    enum Kind: String, Codable { case text, file, image, audio, link }
    let type: Kind
    var text: String? = nil
    var assetID: String? = nil
    var fileID: String? = nil
    var name: String? = nil
    var width: Int? = nil
    var caption: String? = nil

    enum CodingKeys: String, CodingKey {
        case type, text, name, width, caption
        case assetID = "asset_id"
        case fileID = "file_id"
    }
}

struct WorkspaceRow: Equatable {
    var id: String = UUID().uuidString
    var depth: Int
    var content: [WorkspacePart]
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
