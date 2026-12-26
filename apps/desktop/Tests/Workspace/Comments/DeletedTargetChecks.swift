import AppKit

// Two devices for the same author. Drain explicitly to control the order of offline changes.
@MainActor
func checkDeletedCommentTargets(_ fixture: SyncServerFixture, sender: SyncEndpoint,
                                document: String, anchor: CommentAnchor) async throws {
    let token = UUID().uuidString
    let person = try SyncServerFixture.seed(directory: fixture.directory.appending(component: "server"), token: token)
    let binding = sender.binding
    guard person.userID == binding.account?.userID else { throw SyncFailure.invalid }
    let endpoint = try SyncEndpoint(server: binding.server, workspace: binding.workspace,
                                    token: token, account: binding.account)
    let store = try fixture.store("두 번째 기기")
    try store.enableSync(server: binding.server, workspace: binding.workspace, publish: false, account: binding.account)
    try await WorkspaceSync(store: store, endpoint: endpoint).synchronize()
    let owner = WorkspaceWindow(store: store)
    defer { owner.window?.close() }
    try owner.start()
    try owner.openDocument(document)
    let comments = owner.syncUI.comments
    let log = try CommentStore(store)
    let sync = CommentSync(log: log, endpoint: endpoint)
    sync.onChange = comments.onChange
    let id = try comments.add(documentID: document, anchor: anchor, body: "질문")
    try comments.reply(to: id, body: "수정할 답글")
    try comments.reply(to: id, body: "두 기기에서 삭제할 답글")
    try await sync.drain()
    guard let original = try comments.threads(threadID: id).first, original.messages.count == 3 else {
        throw SyncFailure.invalid
    }
    func remove(_ target: String) async throws {
        let deletion = CommentOperation(id: UUID().uuidString, threadID: id, documentID: document,
                                        targetID: target, deleted: true)
        _ = try await sender.submitComment(deletion)
    }
    func resolve(_ value: Bool) async throws {
        let change = CommentOperation(id: UUID().uuidString, threadID: id, documentID: document, resolved: value)
        _ = try await sender.submitComment(change)
    }

    let correction = "오프라인에서 쓴 정정"
    let reply = "재개 후 다시 보낼 답글"
    try comments.edit(original.messages[1].id, in: id, body: correction)
    try comments.delete(original.messages[2].id, in: id)
    try comments.reply(to: id, body: reply)
    for message in original.messages.dropFirst() { try await remove(message.id) }
    try await resolve(true)
    try await sync.drain()
    let reopened = try CommentStore(fixture.store("두 번째 기기", create: false))
    guard let failed = try reopened.threads(threadID: id).first, failed.messages.count == 5,
          failed.messages[1].deleted, failed.messages[2].deleted,
          let draft = failed.messages.first(where: { $0.body == correction }), draft.canDiscard,
          try reopened.retry(), try reopened.pending()?.body == reply else {
        throw WorkspaceIssue("삭제된 댓글의 수정 초안과 재전송할 답글을 구분하지 못했습니다.")
    }
    try await resolve(false)
    try await sync.drain()
    let cursor = try log.cursor()
    guard try !log.retry(), let sent = try comments.threads(threadID: id).first?.messages.first(where: { $0.body == reply }),
          sent.delivery == .sent else { throw SyncFailure.invalid }
    try comments.discardFailedOperation(draft.id, in: id)
    guard try log.cursor() == cursor, try log.pending() == nil,
          try reopened.threads(threadID: id).first?.messages.count == 4 else { throw SyncFailure.invalid }

    // A deletion may arrive even before the other device presses Save.
    let ui = owner.commentUI
    let input = ui.panel.composer.input
    let here = NSRange(location: NSNotFound, length: 0)
    let unsent = "별도로 작성 중인 답글"
    func visible(_ body: String, in view: NSView) -> Bool {
        if let text = view as? NSTextField, text.stringValue == body {
            return text.isSelectable && !text.isHiddenOrHasHiddenAncestor
        }
        return view.subviews.contains { visible(body, in: $0) }
    }
    // Closing an untouched edit must not save the previous body over a later revision.
    func receive(_ body: String) async throws {
        let edit = CommentOperation(id: UUID().uuidString, threadID: id, documentID: document,
                                    body: body, targetID: id)
        _ = try await sender.submitComment(edit)
        try await sync.drain()
        try await awaitComment { visible(body, in: ui.panel) }
    }
    ui.open(id)
    try await awaitComment { visible("질문", in: ui.panel) }
    ui.manage(.edit, messageID: id, in: id)
    guard input.string == "질문" else { throw SyncFailure.invalid }
    ui.panel.close.performClick(nil)
    ui.open(id)
    try await receive("첫 수정")
    ui.manage(.edit, messageID: id, in: id)
    guard input.string == "첫 수정" else { throw SyncFailure.invalid }
    try await receive("두 번째 수정")
    guard input.string == "두 번째 수정" else { throw SyncFailure.invalid }
    input.insertText(" 중", replacementRange: here)
    try await receive("세 번째 수정")
    guard input.string == "두 번째 수정 중" else { throw SyncFailure.invalid }
    ui.panel.back.performClick(nil)
    ui.manage(.edit, messageID: id, in: id)
    guard input.string == "세 번째 수정" else { throw SyncFailure.invalid }
    ui.panel.composer.confirm()
    guard try log.pending() == nil, ui.screen == .thread(id) else { throw SyncFailure.invalid }
    for target in [id, sent.id] {
        ui.open(id)
        try await awaitComment { ui.screen == .thread(id) && !ui.panel.composer.isHidden && ui.panel.retry.isHidden }
        if target == id { input.insertText(unsent, replacementRange: here) }
        guard input.string == unsent else { throw SyncFailure.invalid }
        ui.manage(.edit, messageID: target, in: id)
        guard ui.screen == .edit(thread: id, message: target) else { throw SyncFailure.invalid }
        let text = target == id ? "질문 수정 초안" : "마지막 답글 수정 초안"
        input.selectAll(nil)
        input.insertText(text, replacementRange: here)
        try await remove(target)
        try await sync.drain()
        try await awaitComment { ui.screen == .list && visible(text, in: ui.panel) }
    }
    guard visible(unsent, in: ui.panel), try log.threads(threadID: id).isEmpty else { throw SyncFailure.invalid }
    print("다른 기기에서 삭제한 댓글의 수정 초안 보존, 중복 삭제 제외와 같은 대화의 답글만 재전송 통과")
}
