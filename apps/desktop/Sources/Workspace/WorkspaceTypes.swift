import Foundation

extension String {
    // A separator followed by a combining mark is not a standalone Swift Character.
    var hasWorkspaceSeparator: Bool {
        unicodeScalars.contains { $0 == "/" || $0 == "\\" }
    }

    // Compare sibling names using the same NFC spelling as the server.
    // Keep the typed spelling in the document and the operation log.
    var workspaceNameKey: String {
        if utf8.allSatisfy({ $0 < 128 }) { return self }
        return applyingTransform(StringTransform("NFC"), reverse: false) ?? self
    }

    // macOS can reject a path component with 32 consecutive combining marks
    // after decomposition, even when the original name is well under NAME_MAX.
    var fitsLocalFilename: Bool {
        guard utf8.count <= NAME_MAX,
              let expanded = applyingTransform(StringTransform("NFD"), reverse: false) else { return false }
        var marks = 0
        for scalar in expanded.unicodeScalars {
            marks = scalar.properties.canonicalCombiningClass.rawValue == 0 ? 0 : marks + 1
            if marks >= 32 { return false }
        }
        return true
    }
}

struct WorkspaceEntry: Equatable {
    enum Kind: String { case folder, document, file }
    enum Visibility: Sendable { case workspace, draft, personal }
    let id: String
    let parent: String?
    var name: String
    let kind: Kind
    var revision: Int64 = 0
    var assetID: String? = nil
    // Both drafts and saved personal documents use the owner's private store.
    var visibility: Visibility = .workspace
    var isPrivateEntry: Bool { visibility != .workspace }
    var isDraft: Bool { visibility == .draft }
}

struct WorkspacePart: Codable, Equatable {
    enum Kind: String, Codable { case text, file, image, audio, link, style }
    let type: Kind
    var style: RowStyle? = nil
    var language: String? = nil
    var text: String? = nil
    var marks: Int? = nil
    var href: String? = nil
    var assetID: String? = nil
    var fileID: String? = nil
    var name: String? = nil
    var width: Int? = nil
    var caption: String? = nil

    enum CodingKeys: String, CodingKey {
        case type, style, language, text, marks, href, name, width, caption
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
        self.init(id: id, depth: row.depth, content: parts.formatted(with: row.runs))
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
    case newDocument, newFolder, addFile, importOutline, deleteDraftFolder
    case open, keepOpen, togglePin, rename, move, replaceFile, attach, link

    var opensEntry: Bool { self == .open || self == .keepOpen }
}

struct WorkspaceIssue: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
