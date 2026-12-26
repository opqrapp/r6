import AppKit

/// Keep an observer connected while three independent accounts race to
/// publish edits. The workspace and its per-account document projections
/// have different sequence numbers and different receipt bytes.
@MainActor
func checkConcurrentCollaborators(_ host: WorkspaceWindow, _ client: WorkspaceWindow,
                                  owner: WorkspaceLibrary, scope: ShareScope, directory: URL) async throws {
    guard let document = scope.document else { throw SyncFailure.invalid }
    let space = ShareScope(workspace: scope.workspace, document: nil)

    func participant(_ name: String, _ scope: ShareScope,
                     _ role: CollaborationRole) async throws -> (WorkspaceLibrary, WorkspaceWindow, ShareMember) {
        let token = UUID().uuidString
        let profile = try SyncServerFixture.seed(directory: directory, token: token, account: name)
        let api = AccountAPI(server: owner.api.server, userID: profile.userID, sessionToken: token)
        let library = try WorkspaceLibrary(api: api, profile: profile, offline: false)
        let members = try await owner.api.share(scope, with: profile.email, as: role)
        try await library.refresh()
        guard let choice = library.choices.first, choice.remote?.role == role,
              let member = members.first(where: { $0.userID == profile.userID }) else { throw SyncFailure.invalid }
        let opened = try await library.openChoice(choice)
        return try (library, collaborationWindow(opened, library: library, document: document), member)
    }

    let (team, writer, editor) = try await participant("Ari", space, .editor)
    defer { writer.close() }
    let (review, observer, viewer) = try await participant("Bo", scope, .viewer)
    defer { observer.close() }
    // The window controllers hold their account libraries weakly.
    defer { withExtendedLifetime((team, review)) {} }
    let writers = [host, client, writer]
    let all = writers + [observer]
    guard writer.canOrganize, !observer.canEdit, !observer.canOrganize else { throw SyncFailure.invalid }
    try await eventuallyShared("네 창의 참여자와 권한 일치") {
        all.allSatisfy { window in
            let peers = window.detail.presence.peers
            return peers.count == 3 && Set(peers.map(\.userID)).count == 3
        }
    }
    func firstLine(_ window: WorkspaceWindow) -> String? { window.editor?.outline.rows[0].text }
    func ready() throws -> Bool {
        let text = firstLine(host)
        return try all.allSatisfy { window in
            try window.store.pendingSync() == nil && text == firstLine(window)
        }
    }
    func write(_ text: String, _ target: WorkspaceWindow) throws {
        guard let view = target.editor else { throw SyncFailure.invalid }
        view.endTypingGroup()
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        try target.saveCurrent()
    }

    try await eventuallyShared("세 편집자와 열람자의 초기 본문", ready)
    let baseline = firstLine(host)!
    // Do not yield to the sync workers until all three outboxes are durable.
    let letters = ["봄", "여", "름"]
    for (window, letter) in zip(writers, letters) { try write(letter, window) }
    try await eventuallyShared("같은 위치에서 세 사람이 입력한 글을 관찰자까지 수신", ready)
    let joined = firstLine(host)!
    guard Set(joined.prefix(3)) == Set("봄여름"), joined.dropFirst(3) == baseline,
          let actual = try host.editor?.workspaceRows() else { throw SyncFailure.invalid }
    for target in all {
        guard try target.editor?.workspaceRows() == actual else { throw SyncFailure.invalid }
    }
    try await eventuallyShared("열람자를 포함한 모든 창에서 각 편집자의 글자 뒤에 커서 표시") {
        for (source, letter) in zip(writers, letters) {
            let column = NSMaxRange((joined as NSString).range(of: letter))
            let id = source.detail.presence.clientID
            guard source.editor?.selectedRange() == NSRange(location: column, length: 0) else { return false }
            for window in all where window !== source {
                guard let peer = window.detail.presence.peers.first(where: { $0.clientID == id }),
                      peer.location.endRowID == actual.first?.id, peer.location.endOffset == column,
                      peer.location.endAnchor != nil, !peer.location.hasSelection else { return false }
            }
        }
        return true
    }
    client.editor?.undo(nil)
    try await eventuallyShared("세 사람 중 한 명의 입력만 취소") {
        try ready() && firstLine(host) == joined.filter { $0 != "여" }
    }
    client.editor?.redo(nil)
    try await eventuallyShared("세 사람 중 한 명의 입력만 복구") { try ready() && firstLine(host) == joined }

    // The owner changes access before a disconnected editor has received
    // the downgrade. Its prior authorization must not let the draft escape.
    writer.syncUI.pause()
    try write("미전송 ", writer)
    let draft = "미전송 " + joined
    _ = try await owner.api.share(space, with: editor.email, as: .viewer, existing: editor.userID)
    writer.syncUI.retry()
    try await eventuallyShared("미전송 변경이 있는 작성자를 열람자로 전환") {
        try !writer.canEdit && !writer.canOrganize && writer.store.pendingSync() != nil
    }
    guard firstLine(writer) == draft, firstLine(host) == joined, firstLine(observer) == joined else {
        throw WorkspaceIssue("권한 변경 중 작성자의 미전송 초안을 지우거나 전송했습니다.")
    }
    _ = try await owner.api.share(space, with: editor.email, as: .editor, existing: editor.userID)
    try await eventuallyShared("권한 복구 후 미전송 변경 한 번만 전송") {
        try writer.canEdit && ready() && firstLine(host) == draft
    }
    writer.syncUI.stop()
    observer.syncUI.stop()
    _ = try await owner.api.remove(editor, from: space)
    _ = try await owner.api.remove(viewer, from: scope)
    print("세 편집자의 동시 입력과 선택적 취소, 열람자 수신, 오프라인 권한 회수·복구 후 전송 통과")
}
