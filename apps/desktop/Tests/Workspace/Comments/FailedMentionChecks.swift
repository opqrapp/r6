import Foundation

/// A removed reader cannot be invited back just to unblock the author's outbox.
@MainActor
func checkFailedMentions(_ comments: WorkspaceComments, store: WorkspaceStore, endpoint: SyncEndpoint,
                         api: AccountAPI, reader: ShareMember, thread id: String) async throws {
    comments.refreshMembers()
    try await awaitComment { comments.members.contains { $0.userID == reader.userID } }
    comments.stop()
    let log = try CommentStore(store)
    let cursor = try log.cursor()
    guard let original = try comments.threads(threadID: id).first,
          let reply = original.messages.last, reply.authorID == comments.userID,
          original.messages.first?.mentions == [reader.userID] else { throw SyncFailure.invalid }

    try comments.edit(id, in: id, body: "다시 정정", mentions: [reader.userID])
    try comments.edit(reply.id, in: id, body: "답글 정정", mentions: [reader.userID])
    let new = try comments.add(documentID: original.documentID, anchor: original.anchor,
                               body: "새 질문", mentions: [reader.userID])
    try comments.reply(to: new, body: "추가 내용")
    try comments.resolve(new, resolved: true)
    let scope = ShareScope(workspace: endpoint.binding.workspace, document: nil)
    _ = try await api.remove(reader, from: scope)
    let sync = CommentSync(log: log, endpoint: endpoint)
    try await sync.drain()
    guard let rejected = try log.threads(threadID: id).first,
          let edit = rejected.messages.first?.discardID, edit != id,
          let correction = rejected.messages.last?.discardID, correction != reply.id,
          let question = try log.threads(threadID: new).first, question.retryableIDs.count == 3,
          question.messages.first?.discardID == new, let extra = question.messages.last?.discardID else {
        throw WorkspaceIssue("공유 해제 후 거절된 멘션의 전송 취소 대상을 찾지 못했습니다.")
    }
    func refuse(_ operation: String) throws {
        do {
            try comments.discardFailedOperation(operation, in: id)
            throw SyncFailure.invalid
        } catch WorkspaceStoreError.conflict {}
    }
    try refuse(id)
    try refuse(reply.id)
    guard try log.retry() else { throw SyncFailure.invalid }
    try refuse(edit)
    try await sync.drain()
    try comments.discardFailedOperation(correction, in: id)
    guard try log.threads(threadID: id).first?.messages.last == reply else { throw SyncFailure.invalid }
    try comments.discardFailedOperation(edit, in: id)
    guard try log.threads(threadID: id).first == original else {
        throw WorkspaceIssue("수정 전송을 취소한 뒤 원래 대화가 달라졌습니다.")
    }

    do {
        try comments.discardFailedOperation(new, in: new)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    guard try log.threads(threadID: new).first == question else { throw SyncFailure.invalid }
    try comments.discardFailedOperation(extra, in: new)
    try comments.discardFailedOperation(new, in: new)
    guard try log.threads(threadID: new).isEmpty, try log.cursor() == cursor,
          try log.pending() == nil, try !log.retry() else {
        throw WorkspaceIssue("전송 취소 후 질문에 딸린 상태 변경이 남거나 동기화 위치가 달라졌습니다.")
    }
    print("공유 해제 후 실패한 수정만 취소, 미전송 답글 보호와 새 질문·해결 상태 정리 통과")
}
