import Foundation

struct DocumentViewer: Decodable, Equatable, Sendable {
    static let limit = 128
    let userID: String
    let email: String
    let openedAt: Int64
}

enum DocumentViewRequest: String, Sendable {
    case open, list
}

/// A successful open counts once per document visit, independently of cursor traffic.
struct DocumentVisit {
    private var opened = false
    private var nextList = -TimeInterval.infinity

    func request(active: Bool, canEdit: Bool, now: TimeInterval) -> DocumentViewRequest? {
        if active && !opened { return .open }
        return canEdit && now >= nextList ? .list : nil
    }

    mutating func acknowledged(_ request: DocumentViewRequest, now: TimeInterval) {
        if request == .open { opened = true }
        nextList = now + 15
    }

    mutating func refreshList() {
        nextList = -.infinity
    }
}
