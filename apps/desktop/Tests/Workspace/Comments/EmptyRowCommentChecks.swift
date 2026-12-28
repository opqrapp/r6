import Foundation

@MainActor
func checkEmptyRowComments(_ store: WorkspaceStore, document: String) throws {
    let snapshot = try store.load(document)
    guard var row = snapshot.rows.first, snapshot.rows.count == 1 else { throw SyncFailure.invalid }
    let anchor = CommentAnchor.blank(rowID: row.id)
    let id = UUID().uuidString
    let operation = CommentOperation(id: id, threadID: id, documentID: document, anchor: anchor, body: "첫 질문")
    try operation.validate()
    let page = CommentPage(events: [], hasMore: false, supportsMentionRanges: true, supportsAgents: true,
                           supportsAgentEdits: true)
    let bytes = try JSONEncoder().encode(CommentSubmission(operation, on: page))
    let echoed = try JSONDecoder().decode(CommentOperation.self, from: bytes)
    precondition(echoed == operation && echoed.anchor?.emptyRow == true)
    let legacy = CommentPage(events: [], hasMore: false, supportsMentionRanges: true, supportsAgents: true)
    for unsupported in [legacy, nil] {
        do {
            _ = try CommentSubmission(operation, on: unsupported)
            throw WorkspaceIssue("빈 행을 지원하지 않는 서버에 표시 문구를 원문으로 보냈습니다.")
        } catch WorkspaceStoreError.conflict {}
    }

    let label = CommentSegment(rowID: row.id, start: 0, quote: "빈 행", prefix: "", suffix: "")
    let ordinary = CommentAnchor(segments: [label], withoutSelection: true)
    let hidden = CommentSegment(rowID: id, start: 0, quote: "이전 인용 비공개", prefix: "", suffix: "")
    let privateQuote = CommentAnchor(segments: [hidden], withoutSelection: true)
    precondition(ordinary.isValid && ordinary != anchor && privateQuote.isValid)
    var forged = privateQuote
    forged.emptyRow = true
    precondition(!forged.isValid)
    let shifted = CommentSegment(rowID: row.id, start: 1, quote: "빈 행", prefix: "", suffix: "")
    let context = CommentSegment(rowID: row.id, start: 0, quote: "빈 행", prefix: "", suffix: "문맥")
    for parts in [[label, hidden], [shifted], [context]] {
        precondition(!CommentAnchor(segments: parts, withoutSelection: true, emptyRow: true).isValid)
    }
    precondition(!CommentAnchor(segments: [label], emptyRow: true).isValid)

    let local = try CommentStore(store)
    let user = CommentMember(userID: local.userID, email: "")
    try local.write(operation, author: user)
    guard try local.threads(threadID: id).first?.anchor == anchor,
          try store.load(document).rows == snapshot.rows else { throw SyncFailure.invalid }
    row.content = [.init(type: .text, text: "빈 행")]
    _ = try store.save(document, revision: snapshot.revision, rows: [row])
    let next = UUID().uuidString
    var stale = CommentOperation(id: next, threadID: next, documentID: document, anchor: anchor, body: "다음 질문")
    do {
        try local.write(stale, author: user)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    stale.anchor = ordinary
    try local.write(stale, author: user)
    guard try local.threads(threadID: next).first?.anchor == ordinary else { throw SyncFailure.invalid }
}
