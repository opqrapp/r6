import Foundation

/// Local drafts and confirmed events share one log. A copied or rebound package cannot
/// upload the old account's drafts. A confirmed sequence is never advanced by a POST.
// Like WorkspaceStore, this non-Sendable log belongs to a single connection and executor.
struct CommentStore {
    let store: WorkspaceStore
    let binding: SyncBinding?
    let userID: String
    let isLocal: Bool
    private let scope: String
    private var db: WorkspaceSQL { store.db }

    init(_ store: WorkspaceStore) throws {
        self.store = store
        binding = try WorkspaceStore.readBinding(store.db)
        userID = binding?.account?.userID ?? store.id
        isLocal = binding == nil || binding?.account?.localOnly == true
        var parts = [store.id, binding?.server ?? "", binding?.workspace ?? "", userID,
                     binding?.account?.organizationID ?? "", isLocal ? "local" : "account"]
        if let document = binding?.account?.documentID { parts.append(document) }
        scope = SyncEvent.hash(parts.joined(separator: "\0"))
    }

    private func installed() throws -> Bool {
        try db.one("SELECT count(*) FROM sqlite_schema WHERE type='table' AND name='comment_log'") {
            try $0.number(0) == 1
        }
    }

    // Older workspaces and read-only previews stay unchanged until the first comment.
    private func install() throws {
        if try installed() { return }
        try db.execute("""
            CREATE TABLE IF NOT EXISTS comment_log (
                scope TEXT NOT NULL, id TEXT NOT NULL, thread TEXT NOT NULL, document TEXT NOT NULL,
                seq INTEGER NOT NULL CHECK(seq>=0), event TEXT NOT NULL,
                delivery TEXT NOT NULL CHECK(delivery IN ('sent','pending','failed')),
                seen INTEGER NOT NULL CHECK(seen IN (0,1)), PRIMARY KEY(scope,id)
            ) STRICT;
            CREATE UNIQUE INDEX IF NOT EXISTS comment_seq ON comment_log(scope,seq) WHERE seq>0;
            CREATE INDEX IF NOT EXISTS comment_thread ON comment_log(scope,thread);
            CREATE INDEX IF NOT EXISTS comment_document ON comment_log(scope,document);
            CREATE INDEX IF NOT EXISTS comment_outbox ON comment_log(scope) WHERE delivery='pending';
            """)
    }

    func ensureCurrent() throws {
        guard try WorkspaceStore.readBinding(db) == binding else { throw WorkspaceStoreError.conflict }
    }

    // A document invitation has its own sequence and must never include its siblings.
    private func checkScope(_ operation: CommentOperation) throws {
        if let document = binding?.account?.documentID, operation.documentID != document {
            throw SyncFailure.invalid
        }
    }

    func threads(documentID: String? = nil, threadID: String? = nil) throws -> [CommentThread] {
        try ensureCurrent()
        guard try installed() else { return [] }
        var threads = [String: CommentThread]()
        var order = [String]()
        var query = "SELECT event,delivery,seen FROM comment_log WHERE scope=?"
        var values = [scope]
        if let documentID {
            query += " AND document=?"
            values.append(documentID)
        }
        if let threadID {
            query += " AND thread=?"
            values.append(threadID)
        }
        // Unacknowledged drafts follow committed peer events in their local insertion order.
        query += " ORDER BY seq=0,seq,rowid"
        let decoder = JSONDecoder()
        let _: [Void] = try db.query(query, values) { row in
            let event = try decoder.decode(CommentEvent.self, from: Data(row.string(0).utf8))
            guard let delivery = try CommentDelivery(rawValue: row.string(1)) else { throw WorkspaceStoreError.corrupt }
            let op = event.operation
            try checkScope(op)
            if let anchor = op.anchor {
                guard threads[op.id] == nil else { throw WorkspaceStoreError.corrupt }
                order.append(op.id)
                threads[op.id] = CommentThread(id: op.id, documentID: op.documentID, anchor: anchor, userID: userID)
            }
            guard threads[op.threadID] != nil else { throw WorkspaceStoreError.corrupt }
            try threads[op.threadID]?.apply(event, delivery: delivery, seen: row.number(2) != 0)
        }
        assert(order.count == threads.count)
        return order.compactMap { id in
            guard let thread = threads[id], thread.messages.contains(where: { !$0.deleted }) else { return nil }
            return thread
        }
    }

    @discardableResult
    func write(_ operation: CommentOperation, author: CommentMember) throws -> Int64? {
        try operation.validate()
        try checkScope(operation)
        guard author.userID == userID, author.isValid, isLocal || binding?.account != nil else {
            throw SyncFailure.authentication
        }
        return try db.transaction {
            try ensureCurrent()
            if let anchor = operation.anchor {
                for segment in anchor.segments {
                    if anchor.emptyRow == true {
                        guard let target = try store.branchHeader(segment.rowID), target.documentID == operation.documentID,
                              target.row.content.allSatisfy({ $0.type == .style || ($0.type == .text && $0.text == "") })
                        else { throw WorkspaceIssue("빈 행이 바뀌었습니다. 본문에서 다시 선택하세요.") }
                        continue
                    }
                    let rows = try db.one("SELECT count(*) FROM rows WHERE id=? AND document_id=?",
                                          [segment.rowID, operation.documentID]) { try $0.number(0) }
                    guard rows == 1 else { throw WorkspaceIssue("선택한 행이 바뀌었습니다. 문장을 다시 선택하세요.") }
                }
            }
            try install()
            let event = CommentEvent(operation: operation, author: author)
            try insert(event, delivery: isLocal ? .sent : .pending)
            guard isLocal, try store.isPrivateRepository else { return nil }
            guard let revision = try store.privateRevision(operation.documentID) else {
                throw WorkspaceStoreError.invalidEntry
            }
            return try store.advance(operation.documentID, revision)
        }
    }

    private func insert(_ event: CommentEvent, delivery: CommentDelivery) throws {
        let op = event.operation
        let text = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
        try db.run("""
            INSERT INTO comment_log(scope,id,thread,document,seq,event,delivery,seen)
            VALUES(?,?,?,?,?,?,?,?)
            """, [scope, op.id, op.threadID, op.documentID, String(event.seq), text,
                  delivery.rawValue, event.authorID == userID ? "1" : "0"])
        assert(db.changed())
    }

    func markRead(_ threadID: String) throws -> Bool {
        try ensureCurrent()
        guard try installed() else { return false }
        try db.run("UPDATE comment_log SET seen=1 WHERE scope=? AND thread=? AND seen=0", [scope, threadID])
        return db.changed()
    }

    func cursor() throws -> Int64 {
        guard try installed() else { return 0 }
        return try db.one("SELECT coalesce(max(seq),0) FROM comment_log WHERE scope=? AND seq>0", [scope]) {
            try $0.number(0)
        }
    }

    // Keep pending deletions even when the last visible reply has disappeared.
    func unpublishedMessages() throws -> Set<String> {
        guard !isLocal, try installed() else { return [] }
        let ids: [String] = try db.query("SELECT event FROM comment_log WHERE scope=? AND seq=0", [scope]) {
            let op = try JSONDecoder().decode(CommentEvent.self, from: Data($0.string(0).utf8)).operation
            try checkScope(op)
            return op.targetID ?? op.id
        }
        return Set(ids)
    }

    func hasUnpublishedComments(in documents: Set<String>) throws -> Bool {
        guard !isLocal, try installed() else { return false }
        let pending = try db.query("SELECT DISTINCT document FROM comment_log WHERE scope=? AND seq=0", [scope]) {
            try $0.string(0)
        }
        return !documents.isDisjoint(with: pending)
    }

    func pending(readyOnly: Bool = false) throws -> CommentOperation? {
        try ensureCurrent()
        guard !isLocal, let account = binding?.account, try installed() else { return nil }
        // An agent may read the document even on a reply. Keep later messages in its
        // thread behind it while allowing other conversations to proceed.
        let ready = readyOnly ? """
            AND (NOT EXISTS(SELECT 1 FROM sync_pending WHERE entry=c.document)
                OR (EXISTS(SELECT 1 FROM comment_log root WHERE root.scope=c.scope AND root.id=c.thread AND root.seq>0)
                    AND NOT EXISTS(SELECT 1 FROM comment_log prior
                        WHERE prior.scope=c.scope AND prior.thread=c.thread AND prior.rowid<=c.rowid
                        AND prior.delivery='pending' AND json_type(prior.event,'$.agentRevisions')='object'
                        AND json_type(prior.event,'$.targetID') IS NULL)))
            """ : ""
        return try db.query("""
            SELECT id,event FROM comment_log c WHERE scope=? AND delivery='pending'
            \(ready) ORDER BY rowid LIMIT 1
            """, [scope]) { row in
            let event = try JSONDecoder().decode(CommentEvent.self, from: Data(row.string(1).utf8))
            try checkScope(event.operation)
            guard event.seq == 0, event.authorID == account.userID, try row.string(0) == event.operation.id else {
                throw WorkspaceStoreError.corrupt
            }
            return event.operation
        }.first
    }

    func receive(_ events: [CommentEvent]) throws {
        guard !events.isEmpty else { return }
        try db.transaction {
            try ensureCurrent()
            try install()
            var last = try cursor()
            for var event in events {
                let (next, overflow) = last.addingReportingOverflow(1)
                guard !overflow, event.seq == next else { throw SyncFailure.invalid }
                let op = event.operation
                try checkScope(op)
                if let existing = try db.query("SELECT event FROM comment_log WHERE scope=? AND id=?", [scope, op.id], {
                    try JSONDecoder().decode(CommentEvent.self, from: Data($0.string(0).utf8))
                }).first {
                    guard existing.seq == 0, existing.authorID == userID, event.authorID == userID else {
                        throw SyncFailure.invalid
                    }
                    try event.confirm(existing.operation)
                    try db.run("DELETE FROM comment_log WHERE scope=? AND id=?", [scope, op.id])
                }
                if op.anchor == nil {
                    let count = try db.one("""
                        SELECT count(*) FROM comment_log WHERE scope=? AND id=? AND thread=? AND document=? AND seq>0
                        """, [scope, op.threadID, op.threadID, op.documentID]) { try $0.number(0) }
                    guard count == 1 else { throw SyncFailure.invalid }
                }
                if let target = op.targetID {
                    let original = try db.query("""
                        SELECT event FROM comment_log WHERE scope=? AND id=? AND thread=? AND document=? AND seq>0
                        """, [scope, target, op.threadID, op.documentID]) {
                        try JSONDecoder().decode(CommentEvent.self, from: Data($0.string(0).utf8))
                    }.first
                    guard let original, original.authorID == event.authorID, original.operation.targetID == nil,
                          original.operation.body != nil else { throw SyncFailure.invalid }
                }
                try insert(event, delivery: .sent)
                last = next
            }
        }
    }

    func reject(_ id: String) throws {
        try ensureCurrent()
        try db.run("UPDATE comment_log SET delivery='failed' WHERE scope=? AND id=? AND delivery='pending'",
                   [scope, id])
        guard db.changed() else { throw WorkspaceStoreError.corrupt }
    }

    func retry() throws -> Bool {
        try ensureCurrent()
        guard try installed() else { return false }
        let failed = try db.query("SELECT DISTINCT thread FROM comment_log WHERE scope=? AND delivery='failed'",
                                  [scope]) { try $0.string(0) }
        guard !failed.isEmpty else { return false }
        return try db.transaction {
            let update = try WorkspaceSQL.Update(db, """
                UPDATE comment_log SET delivery='pending' WHERE scope=? AND id=? AND seq=0 AND delivery='failed'
                """)
            var retried = false
            for id in failed {
                guard let thread = try threads(threadID: id).first, !thread.deleted else { continue }
                for operation in thread.retryableIDs {
                    try update.run([scope, operation])
                    guard db.changed() else { throw WorkspaceStoreError.conflict }
                    retried = true
                }
            }
            return retried
        }
    }

    func discardFailedOperation(_ id: String, in thread: String) throws {
        try db.transaction {
            guard let target = try threads(threadID: thread).first,
                  target.messages.contains(where: { $0.authorID == userID && $0.discardID == id }) else {
                throw WorkspaceStoreError.conflict
            }
            if id == thread {
                guard target.messages.count == 1 else {
                    throw WorkspaceIssue("첫 댓글의 전송을 취소하려면 이 토의의 답글 전송을 먼저 취소하세요.")
                }
                // A rejected resolution cannot survive without its unsent root.
                let busy = try db.one("""
                    SELECT count(*) FROM comment_log WHERE scope=? AND thread=? AND (seq<>0 OR delivery<>'failed')
                    """, [scope, thread]) { try $0.number(0) > 0 }
                guard !busy else { throw WorkspaceIssue("댓글 전송이 끝나면 다시 시도하세요.") }
                try db.run("""
                    DELETE FROM comment_log WHERE scope=? AND thread=? AND seq=0 AND delivery='failed'
                    """, [scope, thread])
            } else {
                try db.run("""
                    DELETE FROM comment_log WHERE scope=? AND thread=? AND id=? AND seq=0 AND delivery='failed'
                    """, [scope, thread, id])
            }
            guard db.changed() else { throw WorkspaceStoreError.conflict }
        }
    }
}

extension CommentStore {
    func draftComments(_ document: String) throws -> [DraftComment]? {
        guard try store.isPrivateRepository, try installed() else { return nil }
        let result = try db.query("SELECT event FROM comment_log WHERE scope=? AND document=? ORDER BY rowid",
                                  [scope, document]) { row in
            let event = try JSONDecoder().decode(CommentEvent.self, from: Data(row.string(0).utf8))
            guard event.authorID == userID, event.operation.documentID == document else { throw SyncFailure.invalid }
            return DraftComment(operation: event.operation, createdAt: event.createdAt)
        }
        return result.isEmpty ? nil : result
    }

    func removeDraftComments(_ document: String) throws {
        guard try store.isPrivateRepository, try installed() else { return }
        try db.run("DELETE FROM comment_log WHERE scope=? AND document=?", [scope, document])
    }

    func installDraftComments(_ comments: [DraftComment]?, in document: String) throws {
        guard try store.isPrivateRepository, isLocal else { throw SyncFailure.invalid }
        try removeDraftComments(document)
        guard let comments else { return }
        try install()
        let author = CommentMember(userID: userID, email: "")
        for comment in comments {
            let operation = comment.operation
            try operation.validate()
            guard operation.documentID == document, operation.mentions.isEmpty else { throw SyncFailure.invalid }
            let event = CommentEvent(operation: operation, author: author, createdAt: comment.createdAt)
            try insert(event, delivery: .sent)
        }
        // Reject missing threads or reply targets before committing the new snapshot.
        _ = try threads(documentID: document)
    }
}
