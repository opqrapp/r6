import AppKit

@MainActor
func checkFailedReplies(_ host: WorkspaceWindow, _ client: WorkspaceWindow, document: String) async throws {
    let owner = host.syncUI.comments
    let guest = client.syncUI.comments
    let ui = client.commentUI
    let input = ui.panel.composer.input
    guard let anchor = try owner.threads(documentID: document).first?.anchor else { throw SyncFailure.invalid }
    let gone = try owner.add(documentID: document, anchor: anchor, body: "삭제할 대화")
    let live = try owner.add(documentID: document, anchor: anchor, body: "남아 있을 대화")
    try await awaitComment { try guest.threads(threadID: live).count == 1 }
    try guest.reply(to: live, body: "이미 전송한 답글")
    try await awaitComment {
        try owner.threads(threadID: live).first?.messages.count == 2 &&
            guest.threads(threadID: live).first?.delivery == .sent
    }
    guard let sent = try guest.threads(threadID: live).first?.messages.last else { throw SyncFailure.invalid }

    client.syncUI.pause()
    try guest.reply(to: gone, body: "삭제 후 전송 실패")
    try guest.reply(to: live, body: "해결 후 전송 실패")
    guard let pending = try guest.threads(threadID: gone).first?.messages.last,
          pending.delivery == .pending, !pending.canDiscard else { throw SyncFailure.invalid }
    do {
        try guest.discardFailedOperation(pending.id, in: gone)
        throw SyncFailure.invalid
    } catch WorkspaceStoreError.conflict {}
    ui.open(gone)
    let unsent = "아직 보내지 않은 별도 답글"
    input.insertText(unsent, replacementRange: NSRange(location: NSNotFound, length: 0))
    func hasDraft(_ view: NSView) -> Bool {
        if let text = view as? NSTextField, text.stringValue == unsent {
            return text.isSelectable && !text.isHiddenOrHasHiddenAncestor
        }
        return view.subviews.contains { hasDraft($0) }
    }
    try owner.delete(gone, in: gone)
    try owner.delete(live, in: live)
    try owner.resolve(live, resolved: true)
    try await awaitComment { try CommentStore(host.store).pending() == nil }
    client.syncUI.retry()
    try await awaitComment {
        try guest.threads(threadID: live).first?.delivery == .failed &&
            guest.threads(threadID: gone).first?.delivery == .failed
    }
    try owner.resolve(live, resolved: false)
    try await awaitComment { try guest.threads(threadID: live).first?.resolved == false }
    ui.open(live)
    guard var surviving = try guest.threads(threadID: live).first, !surviving.deleted,
          let failed = surviving.messages.last, failed.canDiscard, !ui.panel.composer.isHidden else {
        throw WorkspaceIssue("확정된 답글이 남아 있는 대화가 사라졌습니다.")
    }
    // A failed correction must not enable discarding the original server message.
    let edit = CommentOperation(id: UUID().uuidString, threadID: live, documentID: document,
                                body: "실패한 정정", targetID: sent.id)
    let author = CommentMember(userID: guest.userID, email: "")
    try surviving.apply(CommentEvent(operation: edit, author: author), delivery: .failed, seen: true)
    guard !surviving.deleted, surviving.messages.first(where: { $0.id == sent.id })?.canDiscard == false else {
        throw SyncFailure.invalid
    }
    do {
        try guest.discardFailedOperation(sent.id, in: live)
        throw SyncFailure.invalid
    } catch WorkspaceStoreError.conflict {}
    let log = try CommentStore(client.store)
    let before = try log.cursor()
    input.insertText("이어 쓸 답글", replacementRange: NSRange(location: NSNotFound, length: 0))
    try guest.discardFailedOperation(failed.id, in: live)
    try await awaitComment { ui.panel.retry.isHidden }
    guard input.string == "이어 쓸 답글", try guest.threads(threadID: live).first?.messages.last == sent else {
        throw WorkspaceIssue("전송 실패한 답글 취소가 다른 초안 또는 이미 전송한 답글에 영향을 줬습니다.")
    }

    ui.open(gone)
    guard let deleted = try guest.threads(threadID: gone).first, deleted.deleted,
          deleted.messages.last?.body == pending.body, ui.panel.composer.isHidden, hasDraft(ui.panel),
          ui.panel.resolve.isHidden, ui.panel.retry.isHidden, try !log.retry() else {
        throw WorkspaceIssue("삭제된 대화에서 답글을 보내거나 다시 시도할 수 있습니다.")
    }
    do {
        try guest.reply(to: gone, body: "전송 불가")
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    try guest.discardFailedOperation(pending.id, in: gone)
    try await awaitComment { ui.screen == .list }
    ui.panel.filters.selectedSegment = CommentFilter.open.rawValue
    ui.panel.filters.sendAction(ui.panel.filters.action, to: ui.panel.filters.target)
    guard hasDraft(ui.panel) else { throw WorkspaceIssue("전송 취소로 작성 중이던 다른 답글도 사라졌습니다.") }
    ui.open(live)
    guard input.string == "이어 쓸 답글", try guest.threads(threadID: gone).isEmpty,
          try log.cursor() == before, try log.pending() == nil else { throw SyncFailure.invalid }
    ui.panel.close.performClick(nil)
    print("삭제된 대화 재전송 방지, 실패한 답글 취소, 기존 답글과 작성 중인 초안 유지 통과")
}
