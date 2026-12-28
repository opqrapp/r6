import Foundation

@MainActor
func checkLocalComments() throws {
    func reject(_ action: () throws -> Void, line: UInt = #line) {
        do {
            try action()
            preconditionFailure("잘못된 댓글 허용 (\(line))")
        } catch {}
    }

    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let store = try fixture.store("로컬")
    let rows = ["첫 줄", "두 번째"].map { WorkspaceRow(depth: 0, content: [.init(type: .text, text: $0)]) }
    let doc = try store.create(.document, name: "회의록", parent: nil, rows: rows)
    let other = try store.create(.document, name: "다른 문서", parent: nil)
    let selection = CommentAnchor(segments: [
        CommentSegment(rowID: rows[0].id, start: 2, quote: "줄", prefix: "첫 ", suffix: ""),
        CommentSegment(rowID: rows[1].id, start: 0, quote: "두", prefix: "", suffix: " 번째"),
    ])
    try checkCommentOrder(document: doc.id, anchor: selection)
    let comments = WorkspaceComments()
    comments.open(store)
    let text = "👩🏽‍💻\t확인 부탁드립니다.\n두 번째 제안은 어떠세요?"
    var changes = 0
    comments.onChange = { _ in changes += 1 }

    for invalid in [" \t\n", "\u{200B}", "한\0글", String(repeating: "가", count: 6000)] {
        reject { try comments.add(documentID: doc.id, anchor: selection, body: invalid) }
    }
    reject { try comments.add(documentID: other.id, anchor: selection, body: text) }
    reject { try comments.add(documentID: doc.id, anchor: selection, body: text, mentions: [UUID().uuidString]) }
    store.db.beforeCommit = { throw WorkspaceStoreError.conflict }
    reject { try comments.add(documentID: doc.id, anchor: selection, body: text) }
    store.db.beforeCommit = nil
    guard changes == 0, try comments.threads().isEmpty else { throw SyncFailure.invalid }

    let id = try comments.add(documentID: doc.id, anchor: selection, body: text)
    try comments.reply(to: id, body: "좋습니다.")
    try comments.resolve(id, resolved: true)
    try comments.resolve(id, resolved: true)
    reject { try comments.reply(to: id, body: "해결 후 답변") }
    guard changes == 3, comments.isLocal, try comments.threads(documentID: other.id).isEmpty,
          let thread = try comments.threads(documentID: doc.id).first,
          thread.resolved, !thread.unread, thread.delivery == .sent, thread.anchor == selection,
          thread.messages.map(\.body) == [text, "좋습니다."], thread.messages.first?.authorID == comments.userID,
          try store.load(doc.id).revision == doc.revision, try store.pendingSync() == nil else {
        throw WorkspaceIssue("댓글이 영향을 주지 않아야 할 본문이나 상태를 변경했습니다.")
    }

    let reopened = try fixture.store("로컬", create: false)
    comments.open(reopened)
    guard try comments.threads() == [thread] else { throw SyncFailure.invalid }
    try comments.resolve(id, resolved: false)
    try comments.reply(to: id, body: "다시 열림")
    guard let messages = try comments.threads().first?.messages, messages.count == 3 else { throw SyncFailure.invalid }
    try comments.edit(id, in: id, body: "수정한 질문")
    guard let edited = try comments.threads().first?.messages.first, edited.edited, !edited.deleted,
          edited.id == id, edited.body == "수정한 질문", edited.createdAt == messages.first?.createdAt else {
        throw WorkspaceIssue("수정한 댓글의 작성 기록이 다릅니다.")
    }
    try comments.delete(id, in: id)
    reject { try comments.edit(id, in: id, body: "삭제한 댓글 편집") }
    guard let deleted = try comments.threads().first?.messages.first, deleted.deleted, !deleted.edited,
          deleted.body == "삭제된 댓글", deleted.mentions.isEmpty else { throw SyncFailure.invalid }
    for reply in messages.dropFirst() { try comments.delete(reply.id, in: id) }
    guard try comments.threads().isEmpty else { throw SyncFailure.invalid }
    reject { try comments.reply(to: id, body: "숨겨진 대화") }
    let privateID = try comments.add(documentID: doc.id, anchor: selection, body: "이 Mac에서만")
    try checkCommentChanges(comments, document: doc.id, anchor: selection, first: privateID)
    try checkEmptyRowComments(store, document: other.id)

    // Publishing a copy must not send its old private notes to the new organization.
    let account = WorkspaceAccount(userID: UUID().uuidString, organizationID: UUID().uuidString, localOnly: false)
    try store.enableSync(server: AppChannel.dev.server, workspace: store.id, publish: true, account: account)
    reject { try comments.reply(to: privateID, body: "이전 연결에서") }
    comments.open(store)
    guard !comments.isLocal, try comments.threads().isEmpty, try CommentStore(store).pending() == nil else {
        throw WorkspaceIssue("다른 계정으로 로컬 댓글이 노출됐습니다.")
    }
    try checkCommentAgentProposals(store, document: doc.id, anchor: selection)
    print("선택 댓글, 로컬 재열기, 해결·다시 열기, 잘못된 본문 거부와 계정 격리 통과")
}

@MainActor
private func checkCommentChanges(_ comments: WorkspaceComments, document: String,
                                 anchor: CommentAnchor, first: String) throws {
    var visible = try comments.threads()
    var change = CommentChange.status
    comments.onChange = { change.include($0) }
    defer { comments.onChange = nil }
    let next = try comments.add(documentID: document, anchor: anchor, body: "추가 질문")
    try comments.reply(to: next, body: "추가 답변")
    precondition(change == .thread(next))
    try change.apply(to: &visible, from: comments)
    guard try visible == comments.threads(), let reply = visible.last?.messages.last else { throw SyncFailure.invalid }
    try comments.delete(next, in: next)
    try comments.delete(reply.id, in: next)
    try change.apply(to: &visible, from: comments)
    precondition(visible.map(\.id) == [first])
    try comments.reply(to: first, body: "첫 질문의 답글")
    change.include(.status)
    precondition(change == .all)
    try change.apply(to: &visible, from: comments)
    guard try visible == comments.threads() else { throw SyncFailure.invalid }
}

// Server timestamps have one-second precision. The latest visible reply decides the order.
private func checkCommentOrder(document: String, anchor: CommentAnchor) throws {
    let me = UUID().uuidString
    let author = CommentMember(userID: UUID().uuidString, email: "peer@example.invalid")
    let first = UUID().uuidString
    let second = UUID().uuidString
    let reply = UUID().uuidString
    func event(_ seq: Int, _ operation: CommentOperation) throws -> CommentEvent {
        let sender = seq == 0 ? CommentMember(userID: me, email: "") : author
        let payload = try JSONEncoder().encode(CommentEvent(operation: operation, author: sender))
        var object = try JSONSerialization.jsonObject(with: payload) as! [String: Any]
        object["seq"] = seq
        object["createdAt"] = 100
        return try JSONDecoder().decode(CommentEvent.self, from: JSONSerialization.data(withJSONObject: object))
    }
    func root(_ id: String, seq: Int) throws -> CommentThread {
        var thread = CommentThread(id: id, documentID: document, anchor: anchor, userID: me)
        let post = CommentOperation(id: id, threadID: id, documentID: document, anchor: anchor,
                                    body: "확인", mentions: [me])
        try thread.apply(event(seq, post), delivery: .sent, seen: false)
        return thread
    }
    var a = try root(first, seq: 1)
    let b = try root(second, seq: 2)
    func expect(_ order: [String]) {
        precondition(CommentFilter.open.conversations([a, b]).map(\.id) == order)
    }
    expect([second, first])
    let response = CommentOperation(id: reply, threadID: first, documentID: document, body: "답글")
    var pending = a
    try pending.apply(event(0, response), delivery: .pending, seen: true)
    precondition(CommentFilter.open.conversations([b, pending]).first?.id == first)
    try a.apply(event(3, response), delivery: .sent, seen: false)
    expect([first, second])
    let deletion = CommentOperation(id: UUID().uuidString, threadID: first, documentID: document,
                                    targetID: reply, deleted: true)
    try a.apply(event(4, deletion), delivery: .sent, seen: false)
    expect([second, first])
}
