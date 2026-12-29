import Foundation

@MainActor
func checkRowAssignment(_ sender: WorkspaceComments, _ receiver: WorkspaceComments,
                        document: String, row: String, store: WorkspaceStore) async throws {
    sender.showDocument(document)
    sender.refreshMembers()
    try await awaitComment { !sender.rowRecipients(for: document).isEmpty }
    let recipients = sender.rowRecipients(for: document)
    guard recipients.count == 1, let person = recipients.first, person.member.userID == receiver.userID,
          sender.rowRecipients(for: UUID().uuidString).isEmpty else { throw SyncFailure.invalid }
    let quote = "예산 👩🏽‍💻 확인 " + person.token
    let tag = (quote as NSString).range(of: person.token)
    guard let anchor = person.rowAnchor(rowID: row, text: quote, range: tag),
          try store.load(document).rows.first?.content.first?.text == quote else { throw SyncFailure.invalid }
    let id = try sender.assign(person, anchor: anchor, document: document)
    let log = try CommentStore(store)
    guard let pending = try log.pending(), pending.assignment == true, pending.id == id,
          pending.mentions == [receiver.userID], pending.body?.contains(quote) == false else {
        throw WorkspaceIssue("할당이 한 사람에게 전달되지 않거나 원문이 댓글에 복제됐습니다.")
    }
    let legacy = CommentPage(events: [], hasMore: false, supportsMentionRanges: true, supportsAgents: true)
    let wire = try legacy.submission(pending)
    guard wire.assignment == nil, wire.anchor?.rowMention == nil, wire.mentions == pending.mentions else {
        throw SyncFailure.invalid
    }
    var receipt = CommentEvent(operation: wire, author: CommentMember(userID: sender.userID, email: ""))
    try receipt.confirm(pending)
    try await awaitComment {
        try receiver.threads(threadID: id).first?.unread == true && sender.threads(threadID: id).first?.delivery == .sent
    }
    guard let thread = try receiver.threads(threadID: id).first, thread.messages.count == 1,
          thread.assigneeID == receiver.userID, thread.inboxItem?.assignedQuote == quote,
          thread.anchor.rowMention == tag, thread.anchor.displayAnchor.quote == person.token,
          thread.inboxItem?.message.mentionRanges == pending.mentionRanges,
          try sender.threads(threadID: id).first?.inboxItem == nil else { throw SyncFailure.invalid }
    try receiver.markRead(id)
    guard let read = try receiver.threads(threadID: id).first, !read.unread, !read.resolved,
          read.assigneeID == receiver.userID else { throw SyncFailure.invalid }
    try receiver.resolve(id, resolved: true)
    try await awaitComment { try sender.threads(threadID: id).first?.resolved == true }
    try sender.edit(id, in: id, body: "일반 댓글로 변경")
    try await awaitComment {
        guard let edited = try receiver.threads(threadID: id).first else { return false }
        return edited.assigneeID == nil && edited.inboxItem == nil && edited.messages.first?.edited == true
    }
    try sender.delete(id, in: id)
    try await awaitComment { try log.pending() == nil && receiver.threads(threadID: id).isEmpty }
    print("행 할당·인박스 수신·읽음과 해결 분리·멘션 해제·이전 서버 호환 통과")
}
