import Foundation

enum PresenceActivity: String, Codable, Sendable {
    case editing, viewing, idle

    var title: String {
        switch self {
        case .editing: "편집 중"
        case .viewing: "보고 있음"
        case .idle: "자리 비움"
        }
    }
}

/// Atom IDs travel alongside UTF-16 fallbacks. Marked text stays local.
struct PresenceLocation: Codable, Equatable, Sendable {
    let clientID: String
    let documentID: String
    let rowID: String
    var offset: Int
    let endRowID: String
    var endOffset: Int
    let outline: Bool
    let viewport: String?
    let activity: PresenceActivity
    var pointerRowID: String?
    var pointerOffset: Int?
    var anchor: SyncTextAnchor?
    var endAnchor: SyncTextAnchor?
    var pointerAnchor: SyncTextAnchor?

    var hasSelection: Bool { outline || rowID != endRowID || offset != endOffset }

    func sameBadge(as other: PresenceLocation) -> Bool {
        activity == other.activity && viewport == other.viewport && rowID == other.rowID
            && endRowID == other.endRowID && pointerRowID == other.pointerRowID && hasSelection == other.hasSelection
    }

    var valid: Bool {
        let offsets = 0...SyncOperation.maxBytes
        let ids = [clientID, documentID, rowID, endRowID, viewport, pointerRowID].compactMap { $0 }
        return offsets.contains(offset) && offsets.contains(endOffset)
            && (pointerRowID == nil) == (pointerOffset == nil)
            && offsets.contains(pointerOffset ?? 0)
            && (pointerAnchor == nil || pointerRowID != nil)
            && [anchor, endAnchor, pointerAnchor].compactMap { $0 }.allSatisfy { atom in
                guard let key = atom.key else { return false }
                return (10...512).contains(key.utf8.count) && key.hasSuffix("8") && RowRank.valid(key)
            }
            && ids.allSatisfy { UUID(uuidString: $0)?.uuidString == $0 }
    }
}

struct PresencePeer: Equatable, Sendable {
    var location: PresenceLocation
    let userID: String
    let email: String
    let role: String

    var clientID: String { location.clientID }
}

extension PresencePeer: Decodable {
    private enum Identity: String, CodingKey { case userID, email, role }

    init(from decoder: Decoder) throws {
        location = try PresenceLocation(from: decoder)
        let fields = try decoder.container(keyedBy: Identity.self)
        userID = try fields.decode(String.self, forKey: .userID)
        email = try fields.decode(String.self, forKey: .email)
        role = try fields.decode(String.self, forKey: .role)
        guard location.valid, UUID(uuidString: userID) != nil,
              !email.isEmpty, email.utf8.count <= 512, email.rangeOfCharacter(from: .controlCharacters) == nil,
              ["owner", "editor", "viewer"].contains(role) else { throw SyncFailure.invalid }
    }
}
