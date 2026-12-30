import Foundation

struct FindDocumentID: Hashable, Sendable {
    let workspaceID: String
    let documentID: String
}

struct FindItem: Equatable, Sendable {
    enum Target: Hashable, Sendable {
        case title
        // Text offsets are in the editor's UTF-16 string. Each attachment occupies one unit.
        case row(id: String, offset: Int)
        case attachment(row: String, offset: Int, caption: Bool)
        case comment(thread: String, message: String)
    }

    struct ID: Hashable, Sendable {
        let workspaceID: String
        let documentID: String
        let target: Target

        var document: FindDocumentID {
            FindDocumentID(workspaceID: workspaceID, documentID: documentID)
        }
    }

    struct Anchor: Equatable, Sendable {
        let row: String
        let offset: Int
    }

    let id: ID
    let path: String
    let text: String
    var anchor: Anchor?
    var documentTitle: String?
    var parentTitle: String?
    var visibility: WorkspaceEntry.Visibility = .workspace
    var isPrivateTab: Bool { visibility != .workspace }
    var privateRevision: Int64?

    var documentName: String { documentTitle ?? path.components(separatedBy: " › ").last ?? path }
    var displayPath: String { parentTitle.map { documentName + " › " + $0 } ?? documentName }
    var fullPath: String { parentTitle.map { path + " › " + $0 } ?? path }
}

struct FindOptions: Equatable, Hashable, Sendable {
    var matchCase = false
    var wholeWord = false
    var regex = false
}

struct FindHit: Equatable, Sendable {
    struct ID: Hashable, Sendable {
        let item: FindItem.ID
        let occurrence: Int
    }

    let item: FindItem
    let occurrence: Int
    let ranges: [NSRange]
    var id: ID { ID(item: item.id, occurrence: occurrence) }

    // A rename can change the path, but a reused row or offset must never redirect a pending open.
    func isSameOccurrence(as other: Self?) -> Bool {
        guard let other else { return false }
        return id == other.id && item.isPrivateTab == other.item.isPrivateTab &&
            ranges == other.ranges && item.text.utf8.elementsEqual(other.item.text.utf8)
    }
}

struct FindResults: Sendable {
    let hits: [FindHit]
    let more: Bool
    var error: String? = nil
}
