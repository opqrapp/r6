import Foundation

@MainActor
func awaitComment(_ predicate: () throws -> Bool, line: UInt = #line) async throws {
    for _ in 0..<200 {
        if try predicate() { return }
        try await Task.sleep(for: .milliseconds(50))
    }
    throw WorkspaceIssue("댓글 수신 시간 초과 (\(line))")
}

@MainActor
func checkCommentRoundTrip() async throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let directory = fixture.directory.appending(component: "server")
    let first = try fixture.store("질문")
    let second = try fixture.store("답변")
    let owner = try SyncServerFixture.seed(directory: directory, token: fixture.token, workspace: first.id)
    let guestToken = UUID().uuidString
    let guest = try SyncServerFixture.seed(directory: directory, token: guestToken, account: "B")
    let outsiderToken = UUID().uuidString
    let outsider = try SyncServerFixture.seed(directory: directory, token: outsiderToken, account: "C")
    try fixture.start()
    let server = "http://" + fixture.address
    let api = AccountAPI(server: server, userID: owner.userID, sessionToken: fixture.token)
    let other = AccountAPI(server: server, userID: guest.userID, sessionToken: guestToken)
    let a = WorkspaceAccount(userID: owner.userID, organizationID: owner.personalOrganizationID, localOnly: false)
    let sender = try SyncEndpoint(server: server, workspace: first.id, token: fixture.token, account: a)
    let tagged = "예산 👩🏽‍💻 확인 @" + guest.email.prefix { $0 != "@" }
    let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: String(tagged))])
    let doc = try first.create(.document, name: "계획", parent: nil, rows: [row])
    try first.enableSync(server: server, workspace: first.id, publish: true, account: a)
    try await WorkspaceSync(store: first, endpoint: sender).synchronize()
    let scope = ShareScope(workspace: first.id, document: nil)
    _ = try await api.share(scope, with: guest.email, as: .editor)
    let shared = try await other.workspace(first.id)
    guard shared.role == .editor, shared.documentID == nil else { throw SyncFailure.invalid }
    let b = WorkspaceAccount(userID: guest.userID, organizationID: shared.organizationID, localOnly: false)
    let receiver = try SyncEndpoint(server: server, workspace: first.id, token: guestToken, account: b)
    try second.enableSync(server: server, workspace: first.id, publish: false, account: b)
    try await WorkspaceSync(store: second, endpoint: receiver).synchronize()
    try await checkMemberRefresh(first, sender)
    let anchor = CommentAnchor(segments: [
        CommentSegment(rowID: row.id, start: 3, quote: "👩🏽‍💻", prefix: "예산 ", suffix: " 확인"),
    ])
    let alice = WorkspaceComments()
    let bob = WorkspaceComments()
    alice.open(first)
    bob.open(second)
    alice.showDocument(doc.id)
    bob.showDocument(doc.id)
    defer { alice.stop(); bob.stop() }
    func unauthorized(_ failure: SyncFailure) { preconditionFailure("유효한 댓글 작성자가 거부됐습니다.") }
    alice.start(sender, accessFailed: unauthorized)
    try await awaitComment { alice.members.contains(where: { $0.userID == guest.userID }) }
    let label = "@" + guest.email.prefix { $0 != "@" }
    let prefix = "📝 \(label) "
    let selected = CommentMentionRange(range: NSRange(location: prefix.utf16.count, length: label.utf16.count),
                                       recipient: 0)
    let id = try alice.add(documentID: doc.id, anchor: anchor, body: "\(prefix)\(label) 확인해 주시겠어요?",
                           mentions: [guest.userID], mentionRanges: [selected])
    let log = try CommentStore(first)
    guard let pending = try log.pending(), try alice.threads().first?.delivery == .pending else {
        throw SyncFailure.invalid
    }
    alice.stop()

    // Reopening after a lost POST response acknowledges the same ID, not a duplicate draft.
    let seq = try await sender.submitComment(pending)
    guard seq == 1, try await sender.submitComment(pending) == seq else { throw SyncFailure.invalid }
    let page = try await sender.comments(after: 0, wait: false)
    guard page.supportsMentionRanges == true, page.events.first?.operation.mentionRanges == [selected] else {
        throw WorkspaceIssue("직접 선택한 멘션의 위치가 전송되지 않았습니다.")
    }
    do {
        try log.receive(page.events + page.events)
        throw WorkspaceIssue("중복 순서가 포함된 응답을 반영했습니다.")
    } catch SyncFailure.invalid {}
    guard try log.cursor() == 0, try log.pending() == pending else { throw SyncFailure.invalid }
    alice.open(first)
    alice.start(sender, accessFailed: unauthorized)
    bob.start(receiver, accessFailed: unauthorized)
    try await awaitComment { try alice.threads().first?.delivery == .sent && bob.threads().count == 1 }
    guard let question = try bob.threads().first, question.received, question.unread, question.anchor == anchor,
          question.messages.first?.mentions == [guest.userID], question.messages.first?.mentionRanges == [selected],
          question.messages.first?.authorEmail == owner.email,
          question.messages.first?.authorID == owner.userID, try log.pending() == nil else {
        throw WorkspaceIssue("멘션 또는 질문 작성자 정보가 다릅니다.")
    }
    try bob.markRead(id)
    guard let read = try bob.threads().first, read.received, !read.unread,
          try alice.threads().first?.received == false else { throw SyncFailure.invalid }
    try bob.reply(to: id, body: "확인했습니다!")
    try await awaitComment { try alice.threads().first?.unread == true && bob.threads().first?.delivery == .sent }
    guard let discussion = try alice.threads().first, discussion.received, discussion.messages.count == 2,
          discussion.messages.last?.authorID == guest.userID, discussion.messages.last?.authorEmail == guest.email,
          try bob.threads().first?.unread == false else { throw SyncFailure.invalid }
    try alice.markRead(id)
    try alice.resolve(id, resolved: true)
    try await awaitComment { try bob.threads().first?.resolved == true && alice.threads().first?.delivery == .sent }
    try bob.resolve(id, resolved: false)
    try await awaitComment { try alice.threads().first?.resolved == false && bob.threads().first?.delivery == .sent }

    do {
        _ = try await fixture.endpoint(first.id, password: outsiderToken).comments(after: 0, wait: false)
        throw SyncFailure.invalid
    } catch SyncFailure.rejected(404) {}
    guard try first.syncCursor() == 1, try second.syncCursor() == 1, try first.pendingSync() == nil,
          try first.load(doc.id).rows == [row], try second.load(doc.id).rows == [row] else {
        throw WorkspaceIssue("댓글 작업이 본문을 다시 저장했습니다.")
    }

    // A paused, stale reply must survive a 409 and only be resubmitted on explicit retry.
    bob.stop()
    try bob.reply(to: id, body: "추가 확인")
    try alice.resolve(id, resolved: true)
    try await awaitComment { try alice.threads().first?.delivery == .sent }
    bob.start(receiver, accessFailed: unauthorized)
    try await awaitComment { try bob.threads().first?.delivery == .failed }
    guard try bob.threads().first?.messages.last?.body == "추가 확인",
          try alice.threads().first?.messages.count == 2 else { throw SyncFailure.invalid }
    try alice.resolve(id, resolved: false)
    try await awaitComment { try bob.threads().first?.resolved == false }
    bob.retry()
    try await awaitComment { try bob.threads().first?.delivery == .sent && alice.threads().first?.messages.count == 3 }

    // An independent comment cursor must survive app and server restarts.
    alice.stop()
    bob.stop()
    fixture.stop()
    try bob.reply(to: id, body: "오프라인 답글")
    let reopened = try fixture.store("답변", create: false)
    bob.open(reopened)
    guard try bob.threads().first?.messages.last?.delivery == .pending else { throw SyncFailure.invalid }
    try fixture.start()
    bob.start(receiver, accessFailed: unauthorized)
    alice.start(sender, accessFailed: unauthorized)
    try await awaitComment { try alice.threads().first?.messages.count == 4 && bob.threads().first?.delivery == .sent }
    guard try alice.threads().first?.messages.last?.body == "오프라인 답글",
          try bob.threads().first?.unread == false else { throw SyncFailure.invalid }
    print("워크스페이스로 초대한 두 계정의 선택 댓글·멘션·답글과 해결/재개, 권한, 중복 전송, 실패 복구 통과")
    try await checkCommentEdits(alice, bob, id: id, sender: sender, receiver: receiver, store: reopened)
    try await checkRowAssignment(alice, bob, document: doc.id, row: row.id, store: first)
    let thread = try alice.add(documentID: doc.id, anchor: anchor, body: "기존 문서의 질문")
    try await awaitComment { try alice.threads().first?.delivery == .sent && bob.threads().first?.id == thread }
    let newRow = WorkspaceRow(depth: 0, content: row.content)
    let fresh = try first.create(.document, name: "게시 전", parent: nil, rows: [newRow])
    let selection = CommentAnchor(segments: [
        CommentSegment(rowID: newRow.id, start: 0, quote: "예산", prefix: "", suffix: " 👩🏽‍💻 확인"),
    ])
    let pendingID = try alice.add(documentID: fresh.id, anchor: selection, body: "게시 준비")
    try alice.reply(to: pendingID, body: "함께 전송될 답글")
    try alice.reply(to: thread, body: "확인 부탁드립니다.")
    try await awaitComment { try bob.threads(documentID: doc.id).first?.messages.count == 2 }
    guard try alice.threads(documentID: fresh.id).first?.delivery == .pending,
          try bob.threads(documentID: fresh.id).isEmpty else { throw SyncFailure.invalid }
    try await WorkspaceSync(store: first, endpoint: sender).synchronize()
    try await WorkspaceSync(store: reopened, endpoint: receiver).synchronize()
    try await awaitComment {
        try bob.threads(documentID: fresh.id).first?.messages.count == 2 && log.pending() == nil
    }
    print("새 문서의 게시 대기 중 기존 대화 답글 우선 전송, 게시 후 질문·답글 순서 보존 통과")
    try await checkRejectedCorrections(alice, bob, sender: sender, receiver: receiver, store: first,
                                       api: api, scope: scope, outsider: outsider, document: doc.id, anchor: anchor)
    try await checkDeletedCommentTargets(fixture, sender: sender, document: doc.id, anchor: anchor)
}

// The first page is immediate. Subsequent pages normally wait for a new comment.
@MainActor
private func checkMemberRefresh(_ store: WorkspaceStore, _ endpoint: SyncEndpoint) async throws {
    let sync = try CommentSync(log: CommentStore(store), endpoint: endpoint)
    defer { sync.stop() }
    var responses = 0
    sync.onMembers = { [weak sync] _ in
        responses += 1
        guard responses < 3 else { return }
        sync?.wake(refreshMembers: true)
        sync?.wake(refreshMembers: true)
    }
    sync.wake()
    try await awaitComment { responses == 3 }
    print("댓글이 오지 않아도 대기 직전 요청한 멤버 명단 갱신 통과")
}

@MainActor
private func checkRejectedCorrections(_ alice: WorkspaceComments, _ bob: WorkspaceComments,
                                      sender: SyncEndpoint, receiver: SyncEndpoint, store: WorkspaceStore,
                                      api: AccountAPI, scope: ShareScope, outsider: AccountProfile,
                                      document: String, anchor: CommentAnchor) async throws {
    let members = try await api.share(scope, with: outsider.email, as: .viewer)
    guard let third = members.first(where: { $0.userID == outsider.userID }) else { throw SyncFailure.invalid }
    alice.refreshMembers()
    bob.refreshMembers()
    let id = try alice.add(documentID: document, anchor: anchor, body: "질문")
    try await awaitComment {
        try bob.threads(threadID: id).count == 1 && alice.members.count == 3 && bob.members.count == 3
    }
    try bob.reply(to: id, body: "답글")
    try await awaitComment { try alice.threads(threadID: id).first?.unread == true }
    try alice.reply(to: id, body: "감사합니다")
    try await awaitComment {
        try bob.threads(threadID: id).first?.unread == true && alice.threads(threadID: id).first?.delivery == .sent
    }
    guard let reply = try bob.threads(threadID: id).first?.messages.first(where: { $0.authorID == bob.userID }) else {
        throw SyncFailure.invalid
    }

    // Both authors edit while offline. Only the newly mentioned reader loses access.
    alice.stop()
    bob.stop()
    try alice.edit(id, in: id, body: "질문 정정", mentions: [third.userID])
    try bob.edit(reply.id, in: id, body: "답글 정정", mentions: [third.userID])
    _ = try await api.remove(third, from: scope)
    alice.start(sender) { _ in preconditionFailure("질문 작성자 권한 오류") }
    bob.start(receiver) { _ in preconditionFailure("답글 작성자 권한 오류") }
    for author in [alice, bob] {
        try await awaitComment { try author.threads(threadID: id).first?.delivery == .failed }
        guard let thread = try author.threads(threadID: id).first, thread.received, thread.unread else {
            throw WorkspaceIssue("정정 전송이 실패했을 때 이미 받은 답글이 받은 댓글에서 사라졌습니다.")
        }
    }

    _ = try await api.share(scope, with: outsider.email, as: .viewer)
    alice.retry()
    bob.retry()
    for author in [alice, bob] {
        try await awaitComment {
            guard let thread = try author.threads(threadID: id).first else { return false }
            return thread.delivery == .sent && thread.messages.count(where: \.edited) == 2 && thread.unread
        }
        try author.markRead(id)
        guard let thread = try author.threads(threadID: id).first, thread.received, !thread.unread else {
            throw SyncFailure.invalid
        }
    }
    print("질문과 답글 수정 실패 및 재전송 후에도 받은 댓글과 읽음 상태 유지 통과")
    try await checkFailedMentions(alice, store: store, endpoint: sender, api: api, reader: third, thread: id)
}

@MainActor
private func checkCommentEdits(_ alice: WorkspaceComments, _ bob: WorkspaceComments, id: String,
                               sender: SyncEndpoint, receiver: SyncEndpoint, store: WorkspaceStore) async throws {
    guard let thread = try alice.threads().first, thread.id == id else { throw SyncFailure.invalid }
    do {
        try bob.edit(id, in: id, body: "다른 사람의 질문")
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    do {
        try bob.delete(id, in: id)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}

    try alice.resolve(id, resolved: true)
    try await awaitComment { try bob.threads().first?.resolved == true && alice.threads().first?.delivery == .sent }
    try alice.edit(id, in: id, body: "수정한 질문")
    try await awaitComment {
        try bob.threads().first?.messages.first?.edited == true && alice.threads().first?.delivery == .sent
    }
    guard let edited = try bob.threads().first, edited.resolved, !edited.received,
          edited.messages.count == thread.messages.count,
          edited.messages.first?.body == "수정한 질문", edited.messages.first?.mentions == [],
          edited.messages.first?.mentionRanges == nil else {
        throw WorkspaceIssue("수정 시 대화 상태나 메시지 수가 변경됐습니다.")
    }

    // Several pages of edits should update the recipient once, preserving the original message ID.
    bob.stop()
    for index in 1...18 {
        let operation = CommentOperation(id: UUID().uuidString, threadID: id, documentID: thread.documentID,
                                         body: "수정 \(index)", mentions: [bob.userID], targetID: id)
        _ = try await sender.submitComment(operation)
    }
    let sync = try CommentSync(log: CommentStore(store), endpoint: receiver)
    var reloads = 0
    sync.onChange = { change in
        precondition(change == .thread(id))
        reloads += 1
    }
    try await sync.drain()
    guard reloads == 1, let updated = try bob.threads().first, updated.unread, updated.received, updated.resolved,
          updated.messages.first?.id == id, updated.messages.first?.body == "수정 18" else {
        throw WorkspaceIssue("여러 페이지의 수정 댓글이 한 번에 반영되지 않았습니다.")
    }
    bob.start(receiver) { _ in preconditionFailure("댓글 권한 오류") }
    try alice.delete(id, in: id)
    try await awaitComment { try bob.threads().first?.messages.first?.deleted == true }
    guard let removed = try bob.threads().first, !removed.unread, !removed.received, removed.resolved,
          removed.messages.first?.mentions == [], removed.messages.first?.body == "삭제된 댓글" else {
        throw WorkspaceIssue("원댓글 삭제 후 답글, 멘션, 해결 상태가 다릅니다.")
    }
    for reply in removed.messages.dropFirst() { try bob.delete(reply.id, in: id) }
    try await awaitComment { try alice.threads().isEmpty && bob.threads().isEmpty }
    print("본인 댓글 편집·삭제, 멘션 갱신, 해결 상태 유지, 빈 대화 숨김과 여러 페이지 수신 통과")
}
