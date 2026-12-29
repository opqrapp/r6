import Foundation

struct CommentMember: Decodable, Equatable, Sendable {
    let userID: String
    let email: String
    var role: CollaborationRole?
    var agentRevision: String?
    var isAgent: Bool { agentRevision != nil }

    // A different Unicode spelling can change the UTF-16 length of the next mention.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.userID == rhs.userID && lhs.role == rhs.role && lhs.agentRevision == rhs.agentRevision
            && lhs.email.utf8.elementsEqual(rhs.email.utf8)
    }

    var isValid: Bool {
        UUID(uuidString: userID)?.uuidString == userID &&
            email.utf8.count <= 512 && email.rangeOfCharacter(from: .controlCharacters) == nil
    }
}

enum CommentDelivery: String, Sendable {
    case sent, pending, failed
}

struct CommentMessage: Equatable, Sendable {
    let id: String
    let authorID: String
    let authorEmail: String
    let isAgent: Bool
    let createdAt: Date
    let sequence: Int64
    // A failed edit of an existing reply does not make the reply itself unsent.
    let unsentReply: Bool
    let detachedEdit: Bool
    // A rejected edit belongs to its operation, never to the confirmed message it covers.
    fileprivate(set) var failedChangeID: String?
    var canDiscard: Bool { delivery == .failed && failedChangeID == nil }
    var discardID: String? { canDiscard ? id : failedChangeID }
    fileprivate(set) var body: String
    fileprivate(set) var mentions: [String]
    fileprivate(set) var mentionRanges: [CommentMentionRange]?
    fileprivate(set) var agentRevisions: [String: String]?
    fileprivate(set) var delivery: CommentDelivery
    fileprivate(set) var edited = false
    fileprivate(set) var deleted = false
    fileprivate let seen: Bool
    fileprivate var addedMention: CommentActivity?
}

struct CommentActivity: Equatable, Sendable {
    let date: Date
    let sequence: Int64
    let seen: Bool
    var order: (Date, Int64) { (date, sequence) }
}

struct CommentInboxItem: Equatable, Sendable {
    let threadID: String
    let documentID: String
    let resolved: Bool
    let message: CommentMessage
    let mention: Bool
    let assignedQuote: String?
    let unread: Bool
    let latest: CommentActivity
}

struct CommentThread: Equatable, Sendable {
    let id: String
    let documentID: String
    let anchor: CommentAnchor
    private(set) var messages: [CommentMessage] = []
    private var originalAssignee: String?
    var assigneeID: String? {
        guard let originalAssignee, let first = messages.first, !first.deleted,
              first.mentions == [originalAssignee], first.agentRevisions == nil else { return nil }
        return originalAssignee
    }
    private(set) var resolved = false
    private(set) var delivery = CommentDelivery.sent
    private(set) var retryableIDs: [String] = []
    private let userID: String
    private var positions: [String: Int] = [:]

    init(id: String, documentID: String, anchor: CommentAnchor, userID: String) {
        self.id = id
        self.documentID = documentID
        self.anchor = anchor
        self.userID = userID
    }

    func hasAgentReply(id: String, authorID: String) -> Bool {
        guard let index = positions[id] else { return false }
        let reply = messages[index]
        return reply.isAgent && reply.authorID == authorID && reply.delivery == .sent
    }

    var lastVisibleMessage: CommentMessage? { messages.last { !$0.deleted } }
    var received: Bool { inboxItem != nil }
    var unread: Bool { inboxItem?.unread == true }
    var deleted: Bool {
        messages.first?.deleted == true && !messages.contains { !$0.deleted && !$0.unsentReply }
    }

    var inboxItem: CommentInboxItem? {
        var participating = false
        var latest: CommentActivity?
        var preview: (message: CommentMessage, mention: Bool, rank: (Int, Date, Int64))?
        for message in messages where !message.deleted {
            if message.authorID == userID {
                // A failed correction does not undo participation by the original message.
                if !message.unsentReply { participating = true }
                continue
            }
            let mention = message.mentions.contains(userID)
            guard participating || mention else { continue }
            let activity = message.addedMention ?? CommentActivity(
                date: message.createdAt, sequence: message.sequence, seen: message.seen
            )
            if latest.map({ $0.order < activity.order }) ?? true { latest = activity }
            // A later reply must not bury an unread mention. Reading never changes row order.
            let priority = activity.seen ? 0 : (mention ? 2 : 1)
            let rank = (priority, activity.date, activity.sequence)
            if let preview, preview.rank >= rank { continue }
            preview = (message, mention, rank)
        }
        guard let preview, let latest else { return nil }
        return CommentInboxItem(threadID: id, documentID: documentID, resolved: resolved,
                                message: preview.message, mention: preview.mention,
                                assignedQuote: assigneeID == userID ? anchor.quote : nil,
                                unread: preview.rank.0 > 0, latest: latest)
    }

    mutating func apply(_ event: CommentEvent, delivery: CommentDelivery, seen: Bool) throws {
        let operation = event.operation
        guard operation.documentID == documentID, operation.threadID == id,
              (operation.anchor != nil) == messages.isEmpty else { throw WorkspaceStoreError.corrupt }
        if let status = operation.resolved {
            if delivery != .failed { resolved = status }
        } else if let target = operation.targetID {
            guard let index = positions[target], messages[index].authorID == event.authorID else {
                throw WorkspaceStoreError.corrupt
            }
            // A second device deleted the target. Keep the local text under its own
            // operation ID for copying or discarding, never as a retryable reply.
            if messages[index].deleted {
                if delivery != .sent, operation.body != nil {
                    guard event.seq == 0, event.authorID == userID else { throw WorkspaceStoreError.corrupt }
                    try append(event, delivery: delivery, seen: seen)
                }
                return
            }
            messages[index].delivery = delivery
            messages[index].failedChangeID = delivery == .failed ? operation.id : nil
            if operation.deleted == true, delivery != .failed {
                messages[index].deleted = true
                messages[index].edited = false
                messages[index].body = "삭제된 댓글"
                messages[index].mentions = []
                messages[index].mentionRanges = nil
                messages[index].agentRevisions = nil
            } else if let body = operation.body {
                if !operation.mentions.contains(userID) {
                    messages[index].addedMention = nil
                } else if !messages[index].mentions.contains(userID) {
                    messages[index].addedMention = CommentActivity(date: event.createdAt, sequence: event.seq, seen: seen)
                }
                messages[index].edited = true
                messages[index].body = body
                messages[index].mentions = operation.mentions
                messages[index].mentionRanges = operation.mentionRanges
                messages[index].agentRevisions = operation.agentRevisions
            }
        } else {
            try append(event, delivery: delivery, seen: seen)
        }
        if delivery == .failed { retryableIDs.append(operation.id) }
        if delivery == .failed || self.delivery == .sent { self.delivery = delivery }
    }

    private mutating func append(_ event: CommentEvent, delivery: CommentDelivery, seen: Bool) throws {
        let operation = event.operation
        guard let body = operation.body else { throw WorkspaceStoreError.corrupt }
        if operation.assignment == true { originalAssignee = operation.mentions.first }
        if operation.targetID == nil { positions[operation.id] = messages.count }
        messages.append(CommentMessage(id: operation.id, authorID: event.authorID, authorEmail: event.authorEmail,
                                       isAgent: event.isAgent, createdAt: event.createdAt, sequence: event.seq,
                                       unsentReply: operation.anchor == nil && delivery != .sent,
                                       detachedEdit: operation.targetID != nil, body: body, mentions: operation.mentions,
                                       mentionRanges: operation.mentionRanges, agentRevisions: operation.agentRevisions,
                                       delivery: delivery, seen: seen))
    }
}

/// Only these fields can be submitted. Identity, sequence and time come from the server.
struct CommentOperation: Codable, Equatable, Sendable {
    let id: String
    let threadID: String
    let documentID: String
    var anchor: CommentAnchor?
    var body: String?
    var mentions: [String] = []
    var mentionRanges: [CommentMentionRange]?
    var agentRevisions: [String: String]?
    var assignment: Bool?
    var resolved: Bool?
    var targetID: String?
    var deleted: Bool?

    func validate() throws {
        guard [id, threadID, documentID].allSatisfy({ UUID(uuidString: $0)?.uuidString == $0 }),
              (id == threadID) == (anchor != nil), anchor?.isValid != false else {
            throw WorkspaceIssue("댓글을 남길 구절을 확인하세요. 최대 64행, 16 KiB까지 선택할 수 있습니다.")
        }
        if let targetID {
            guard UUID(uuidString: targetID)?.uuidString == targetID, targetID != id,
                  anchor == nil, resolved == nil else { throw SyncFailure.invalid }
        }
        if let deleted, !deleted || targetID == nil { throw SyncFailure.invalid }
        if let assignment {
            guard assignment, let anchor, anchor.segments.count == 1, anchor.emptyRow != true,
                  !anchor.quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  mentions.count == 1, agentRevisions == nil else { throw SyncFailure.invalid }
        }
        if resolved != nil || deleted != nil {
            guard anchor == nil, body == nil, mentions.isEmpty, mentionRanges == nil,
                  agentRevisions == nil else { throw SyncFailure.invalid }
            return
        }
        guard let body, body.utf8.count <= 16 << 10, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              body.unicodeScalars.allSatisfy({ scalar in
                  scalar.value == 9 || scalar.value == 10 || scalar.properties.generalCategory != .control
              }) else {
            throw WorkspaceIssue("댓글은 공백 이외의 글자를 포함해 최대 16 KiB까지 쓸 수 있습니다.")
        }
        guard mentions.count <= 16, Set(mentions).count == mentions.count,
              mentions.allSatisfy({ UUID(uuidString: $0)?.uuidString == $0 }) else {
            throw WorkspaceIssue("댓글 하나에 최대 16명을 멘션할 수 있습니다.")
        }
        if let mentionRanges { try CommentMentionRange.validate(mentionRanges, body: body, recipients: mentions.count) }
        if let agentRevisions {
            guard !agentRevisions.isEmpty, agentRevisions.count <= mentions.count,
                  agentRevisions.allSatisfy({ mentions.contains($0.key) && UUID(uuidString: $0.value)?.uuidString == $0.value })
            else { throw SyncFailure.invalid }
        }
    }
}

struct CommentEvent: Codable, Sendable {
    private(set) var operation: CommentOperation
    let seq: Int64
    let authorID: String
    let authorEmail: String
    let isAgent: Bool
    let createdAt: Date

    init(operation: CommentOperation, author: CommentMember, createdAt: Date = Date()) {
        self.operation = operation
        seq = 0
        authorID = author.userID
        authorEmail = author.email
        isAgent = false
        self.createdAt = createdAt
    }

    mutating func confirm(_ pending: CommentOperation) throws {
        // Older servers echo only the IDs. Keep this Mac's exact selections for the same bytes.
        if operation.mentionRanges == nil, let marks = pending.mentionRanges {
            guard let body = operation.body, let sent = pending.body,
                  body.utf8.elementsEqual(sent.utf8) else { throw SyncFailure.invalid }
            operation.mentionRanges = marks
        }
        if operation.anchor?.withoutSelection == nil, pending.anchor?.withoutSelection == true {
            operation.anchor?.withoutSelection = true
        }
        if operation.assignment == nil { operation.assignment = pending.assignment }
        if operation.anchor?.rowMention == nil { operation.anchor?.rowMention = pending.anchor?.rowMention }
        guard operation == pending else { throw SyncFailure.invalid }
    }

    private enum CodingKeys: CodingKey { case seq, authorID, authorEmail, isAgent, createdAt }

    init(from decoder: Decoder) throws {
        operation = try CommentOperation(from: decoder)
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        seq = try fields.decode(Int64.self, forKey: .seq)
        authorID = try fields.decode(String.self, forKey: .authorID)
        authorEmail = try fields.decode(String.self, forKey: .authorEmail)
        isAgent = try fields.decodeIfPresent(Bool.self, forKey: .isAgent) ?? false
        createdAt = try fields.decode(Date.self, forKey: .createdAt)
        guard seq >= 0, CommentMember(userID: authorID, email: authorEmail).isValid else { throw SyncFailure.invalid }
        try operation.validate()
    }

    func encode(to encoder: Encoder) throws {
        try operation.encode(to: encoder)
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(seq, forKey: .seq)
        try fields.encode(authorID, forKey: .authorID)
        try fields.encode(authorEmail, forKey: .authorEmail)
        if isAgent { try fields.encode(true, forKey: .isAgent) }
        try fields.encode(createdAt, forKey: .createdAt)
    }
}
