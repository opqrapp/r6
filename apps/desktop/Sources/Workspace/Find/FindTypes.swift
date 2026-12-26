import Foundation

struct FindItem: Equatable, Sendable {
    enum Target: Hashable, Sendable {
        // Text offsets are in the editor's UTF-16 string. Each attachment occupies one unit.
        case row(id: String, offset: Int)
        case attachment(row: String, offset: Int, caption: Bool)
        case comment(thread: String, message: String)
    }

    struct ID: Hashable, Sendable {
        let workspaceID: String
        let documentID: String
        let target: Target
    }

    let id: ID
    let path: String
    let text: String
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
}

struct FindResults: Sendable {
    let hits: [FindHit]
    let more: Bool
    var error: String? = nil
}
