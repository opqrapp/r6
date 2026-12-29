import Foundation

// A private snapshot carries only the author's own operations. Each Mac uses its local
// repository ID for authorship, keeping edits and deletions available after a pull.
struct DraftComment: Codable, Sendable {
    let operation: CommentOperation
    let createdAt: Date
}

extension DraftComment {
    // Conflict copies coexist with their original. Remap both the anchor and the entire
    // reply/edit chain so the two documents never share a thread or an operation ID.
    static func copy(_ comments: [DraftComment], to document: String,
                     rows: [String: String]) throws -> [DraftComment] {
        let ids = Dictionary(uniqueKeysWithValues: comments.map { ($0.operation.id, UUID().uuidString) })
        func mapped(_ id: String) throws -> String {
            guard let mapped = ids[id] else { throw SyncFailure.invalid }
            return mapped
        }
        return try comments.map { comment in
            let op = comment.operation
            let anchor = op.anchor.map { original in
                let segments = original.segments.map { item in
                    CommentSegment(rowID: rows[item.rowID] ?? item.rowID, start: item.start,
                                   quote: item.quote, prefix: item.prefix, suffix: item.suffix)
                }
                return CommentAnchor(segments: segments, withoutSelection: original.withoutSelection,
                                     emptyRow: original.emptyRow)
            }
            let next = try CommentOperation(id: mapped(op.id), threadID: mapped(op.threadID), documentID: document,
                                            anchor: anchor, body: op.body, resolved: op.resolved,
                                            targetID: op.targetID.map(mapped), deleted: op.deleted)
            return DraftComment(operation: next, createdAt: comment.createdAt)
        }
    }

    // An unopened space has no local log. Replay only this snapshot, without joining
    // a workspace discussion or exposing comments that have since been edited or deleted.
    static func searchThreads(_ comments: [DraftComment], in document: String) throws -> [CommentThread] {
        let author = CommentMember(userID: document, email: "")
        var threads = [String: CommentThread]()
        var order = [String]()
        var ids = Set<String>()
        for comment in comments {
            let op = comment.operation
            try op.validate()
            guard op.documentID == document, op.mentions.isEmpty, ids.insert(op.id).inserted else {
                throw SyncFailure.invalid
            }
            if let anchor = op.anchor {
                order.append(op.id)
                threads[op.id] = CommentThread(id: op.id, documentID: document, anchor: anchor, userID: author.userID)
            }
            guard threads[op.threadID] != nil else { throw SyncFailure.invalid }
            let event = CommentEvent(operation: op, author: author, createdAt: comment.createdAt)
            try threads[op.threadID]?.apply(event, delivery: .sent, seen: true)
        }
        return order.compactMap { threads[$0] }
    }
}
