import AppKit

/// Real account endpoints, independent SQLite stores, AppKit editors and continuous sync workers.
/// The dedicated worktree server is also where the login and restart checks run.
@MainActor
func checkCollaboration(library: WorkspaceLibrary, directory: URL) async throws {
    let account = library.profile
    let token = UUID().uuidString
    let guest = try SyncServerFixture.seed(directory: directory, token: token, account: "June")
    let second = AccountAPI(server: library.api.server, userID: guest.userID, sessionToken: token)
    let invited = try WorkspaceLibrary(api: second, profile: guest, offline: false)
    let owned = try await library.create(name: "디자인 리뷰", organizationID: account.personalOrganizationID)
    let store = owned.store
    let parent = try store.create(.folder, name: "공개하지 않은 상위 폴더", parent: nil)
    func line(_ text: String, depth: Int = 0) -> WorkspaceRow {
        WorkspaceRow(depth: depth, content: [.init(type: .text, text: text)])
    }
    let rows = [line("회의 안건"), line("일정", depth: 1), line("다음 단계")]
    let doc = try store.create(.document, name: "제품 회의", parent: parent.id, rows: rows)
    let endpoint = try SyncEndpoint(api: library.api, binding: owned.binding)
    try await WorkspaceSync(store: store, endpoint: endpoint).synchronize()
    let scope = ShareScope(workspace: owned.binding.workspace, document: doc.id)
    let members = try await library.api.share(scope, with: guest.email, as: .viewer)
    guard members.count == 2, let member = members.first(where: { $0.userID == guest.userID }),
          member.role == .viewer, !member.readOnly else { throw WorkspaceIssue("보기 초대에 실패했습니다.") }
    try await invited.refresh()
    guard invited.choices.count == 1, let choice = invited.choices.first, choice.remote?.documentID == doc.id,
          choice.remote?.role == .viewer, !choice.isDefault, choice.id != owned.binding.workspace else {
        throw WorkspaceIssue("초대받은 문서를 찾을 수 없습니다.")
    }
    let received = try await invited.openChoice(choice)
    guard received.binding.account?.documentID == doc.id, try received.store.entries().count == 1,
          try received.store.entries().first?.parent == nil, try received.store.load(doc.id).rows == rows else {
        throw WorkspaceIssue("문서 초대가 다른 항목을 포함합니다.")
    }
    let people = try await second.members(in: ShareScope(workspace: choice.id, document: nil))
    guard Set(people.map(\.userID)) == [guest.userID, account.userID] else { throw SyncFailure.invalid }
    let host = try collaborationWindow(owned, library: library, document: doc.id)
    defer { host.close() }
    let client = try collaborationWindow(received, library: invited, document: doc.id)
    defer { client.close() }
    client.panel.configureExplorer(library: invited, currentID: choice.id)
    guard !client.panel.shares.isHidden,
          client.panel.sharingMenu(invited).items.contains(where: {
              ($0.representedObject as? WorkspaceChoice)?.id == choice.id && $0.title.contains("보기 전용")
          }) else { throw WorkspaceIssue("공유받은 항목에 문서가 표시되지 않았습니다.") }
    guard let local = host.editor, let remote = client.editor, !remote.isEditable, !client.canOrganize,
          host.canEdit, host.canOrganize, !host.detail.presence.share.isHidden else { throw SyncFailure.invalid }
    let original = remote.string
    remote.insertText("금지", replacementRange: NSRange(location: NSNotFound, length: 0))
    remote.insertNewline(nil)
    remote.deleteBackward(nil)
    guard remote.string == original, client.window?.isDocumentEdited == false else {
        throw WorkspaceIssue("보기 전용 창에 편집이 반영되었습니다.")
    }
    try await eventuallyShared("서로의 접속 상태") {
        host.detail.presence.peers.first?.userID == guest.userID &&
            client.detail.presence.peers.first?.userID == account.userID
    }
    let opened = PresenceLocation(clientID: client.detail.presence.clientID, documentID: doc.id,
                                  rowID: rows[0].id, offset: 0, endRowID: rows[0].id, endOffset: 0,
                                  outline: false, viewport: nil, activity: .viewing)
    let viewerPage = try await second.presence(opened, in: choice.id, view: .open)
    guard viewerPage.viewers == nil, let here = host.detail.presence.snapshot(for: host) else {
        throw WorkspaceIssue("보기 전용 응답에 열람 기록이 노출됐습니다.")
    }
    let history = try await library.api.presence(here, in: scope.workspace, view: .list)
    guard history.viewers?.map(\.userID) == [guest.userID] else {
        throw WorkspaceIssue("공유 문서를 연 계정의 기록을 찾을 수 없습니다.")
    }
    let link = try await checkDocumentLinks(library, invited, in: client, workspace: scope.workspace,
                                            document: doc.id, row: rows[1].id)
    remote.setSelectedRange(NSRange(location: 1, length: 2))
    try await eventuallyShared("열람자의 선택과 위치") {
        guard let peer = host.detail.presence.peers.first else { return false }
        return peer.location.rowID == rows[0].id && peer.location.offset == 1 && peer.location.endOffset == 3
    }
    print("별도 계정의 문서 한정 초대·보기 전용·접속 및 선택 위치 통과")
    let question = try await checkViewerComments(host, client, document: doc.id, row: rows[0].id)
    _ = try await library.api.share(scope, with: member.email, as: .editor, existing: member.userID)
    try await eventuallyShared("열람자에서 편집자로 전환") {
        remote.isEditable && !client.canOrganize && client.syncUI.comments.canPost
    }
    try client.syncUI.comments.reply(to: question, body: "검토했습니다.")
    try await eventuallyShared("문서 편집자 답글 수신") {
        try host.syncUI.comments.threads(threadID: question).first?.messages.last?.authorID == guest.userID
    }
    try await checkLiveEdits(host, client, first: local, second: remote)
    try await checkSameBlockPresence(host, client)
    try await checkLiveBoundary(host, client, first: local, second: remote)
    try await checkConcurrentCollaborators(host, client, owner: library, scope: scope, directory: directory)
    guard let location = client.detail.presence.snapshot(for: client) else { throw SyncFailure.invalid }
    let revision = invited.accessRevision
    let pending = try await second.presence(location, in: choice.id, view: .list)
    guard pending.role == .editor, pending.viewers != nil else { throw SyncFailure.invalid }
    _ = try await library.api.share(scope, with: member.email, as: .viewer, existing: member.userID)
    try await eventuallyShared("편집 중 권한 회수") { !remote.isEditable && !client.syncUI.comments.canPost }
    client.collaboration.receivePresence(pending, since: revision)
    guard !remote.isEditable, !client.canEdit, !client.syncUI.comments.canPost,
          client.detail.presence.badges.allSatisfy({ $0.live && $0.openedAt == nil }) else {
        throw WorkspaceIssue("늦게 도착한 접속 상태가 회수된 편집 권한을 되살렸습니다.")
    }
    let beforeConfirmation = invited.accessRevision
    await client.collaboration.verifyAccess()
    client.collaboration.receivePresence(pending, since: beforeConfirmation)
    guard !client.canEdit else {
        throw WorkspaceIssue("재확인한 보기 전용 권한이 이전 응답으로 덮어써졌습니다.")
    }
    let cached = try WorkspaceLibrary(api: second, profile: invited.profile, offline: true)
    guard cached.access(for: received.binding, at: received.store.url)?.role == .viewer else {
        throw WorkspaceIssue("오프라인 열람 권한이 저장되지 않았습니다.")
    }
    var removed = false
    client.syncUI.onAccessFailure = { failure in
        if case .rejected(404) = failure {
            removed = true
            client.syncUI.stop()
        }
    }
    defer { client.syncUI.onAccessFailure = nil }
    _ = try await library.api.remove(member, from: scope)
    try await eventuallyShared("초대 취소") { removed && host.detail.presence.peers.isEmpty }
    try await checkDeniedLink(link, in: invited)
    client.panel.configureExplorer(library: invited, currentID: choice.id)
    guard client.panel.shares.isHidden else { throw WorkspaceIssue("공유 해제 후 목록에 항목이 남아 있습니다.") }
    guard invited.choices.isEmpty, invited.copies.isEmpty else { throw SyncFailure.invalid }
    let space = ShareScope(workspace: scope.workspace, document: nil)
    let list = try await library.api.share(space, with: guest.email, as: .editor)
    let viaLink = try await invited.resolve(link)
    guard viaLink.id == scope.workspace else { throw SyncFailure.invalid }
    guard let full = invited.choices.first, full.id == scope.workspace, full.remote?.role == .editor,
          list.contains(where: { $0.userID == guest.userID }) else { throw SyncFailure.invalid }
    let shared = try await invited.openChoice(full)
    guard try shared.store.entries().count == store.entries().count,
          invited.access(for: shared.binding, at: shared.store.url)?.canOrganize == true else {
        throw WorkspaceIssue("워크스페이스 초대가 반영되지 않았습니다.")
    }
    try await second.leaveShare(full.id)
    try await invited.refresh()
    guard invited.choices.isEmpty, invited.copies.isEmpty else { throw SyncFailure.invalid }
    print("편집 권한 변경·오프라인 열람·공유 해제·전체 공간 재초대·공유 나가기 통과")
}

@MainActor
func collaborationWindow(_ opened: OpenWorkspace, library: WorkspaceLibrary,
                         document: String) throws -> WorkspaceWindow {
    let window = WorkspaceWindow(store: opened.store)
    window.remoteID = opened.binding.workspace
    window.lease = opened.lease
    try window.start()
    try window.openDocument(document)
    window.editor?.allowsMotion = false
    window.collaboration.configure(in: window, library: library, binding: opened.binding)
    try window.syncUI.authorize(SyncEndpoint(api: library.api, binding: opened.binding))
    return window
}

@MainActor
func eventuallyShared(_ label: String, _ ready: () throws -> Bool) async throws {
    for _ in 0..<200 {
        if try ready() { return }
        try await Task.sleep(for: .milliseconds(50))
    }
    throw WorkspaceIssue("협업 응답 대기 시간 초과 · " + label)
}

@MainActor
private func checkLiveEdits(_ host: WorkspaceWindow, _ client: WorkspaceWindow,
                            first: OutlineEditor, second: OutlineEditor) async throws {
    let here = NSRange(location: NSNotFound, length: 0)
    let source = "회의 안건"
    func type(_ text: String, into editor: OutlineEditor, at position: Int) {
        editor.setSelectedRange(NSRange(location: position, length: 0))
        editor.insertText(text, replacementRange: here)
    }
    func both(_ text: String) -> Bool {
        first.outline.rows[0].text == text && second.outline.rows[0].text == text
    }
    client.syncUI.pause()
    type(" 확인", into: second, at: source.utf16.count)
    try client.saveCurrent()
    type("🌿 ", into: first, at: 0)
    try host.saveCurrent()
    try await eventuallyShared("먼저 저장한 편집의 수신 확인") { try host.store.pendingSync() == nil }
    let pendingContent = second.workspace
    client.syncUI.retry()
    let merged = "🌿 회의 안건 확인"
    try await eventuallyShared("같은 행의 동시 편집") { both(merged) }
    guard first === host.editor, second === client.editor, pendingContent === second.workspace,
          second.selection().start == merged.utf16.count, client.window?.undoManager?.canUndo == true else {
        let undo = client.window?.undoManager?.canUndo == true
        throw WorkspaceIssue("편집기 유지 \(first === host.editor), \(second === client.editor) · 선택 \(second.selection()) · 실행 취소 \(undo)")
    }
    second.undo(nil)
    try await eventuallyShared("상대방의 앞부분을 남기고 내 입력만 취소") { both("🌿 회의 안건") }
    second.redo(nil)
    try await eventuallyShared("내 입력 다시 실행") { both(merged) }
    let caret = merged.utf16.count
    second.setSelectedRange(NSRange(location: caret, length: 0))
    second.setMarkedText("ㅈ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    guard second.hasMarkedText() else { throw SyncFailure.invalid }
    type("주간 ", into: first, at: 0)
    try host.saveCurrent()
    try await eventuallyShared("한글 조합 중 상대방 업로드") { try host.store.pendingSync() == nil }
    guard second.hasMarkedText(), second.outline.rows[0].text == merged else { throw SyncFailure.invalid }
    second.insertText("중", replacementRange: here)
    try await eventuallyShared("한글 조합 확정과 원격 삽입") { both("주간 " + merged + "중") }
    second.setSelectedRange(NSRange(location: 6, length: 2))
    let content = second.workspace
    type(" · ", into: first, at: 0)
    try await eventuallyShared("앞부분 변경 후 선택 유지") {
        second.selectedRange() == NSRange(location: 9, length: 2)
    }
    guard content === second.workspace, try first.workspaceRows() == second.workspaceRows() else {
        throw WorkspaceIssue("일반 입력을 수신할 때 다른 행까지 다시 만들었습니다.")
    }
    print("오프라인 동시 편집·같은 행의 내 입력만 취소 및 복구·한글 조합·선택 보존 통과")
}

@MainActor
private func checkLiveBoundary(_ host: WorkspaceWindow, _ client: WorkspaceWindow,
                               first: OutlineEditor, second: OutlineEditor) async throws {
    func match(_ count: Int, _ end: String) -> Bool {
        first.outline.rows.count == count && first.outline.rows.last?.text == end &&
            first.outline.rows.map(\.text) == second.outline.rows.map(\.text)
    }
    client.syncUI.pause()
    second.setSelectedRange(NSRange(location: second.string.utf16.count, length: 0))
    second.insertText(" 완료", replacementRange: NSRange(location: NSNotFound, length: 0))
    try client.saveCurrent()
    first.setSelectedRange(NSRange(location: first.lines[2].start + 3, length: 0))
    first.insertNewline(nil)
    try host.saveCurrent()
    try await eventuallyShared("행 분할 전송") { try host.store.pendingSync() == nil }
    client.syncUI.retry()
    try await eventuallyShared("분리된 뒷행에 오프라인 편집 적용") { match(4, "단계 완료") }
    guard second.selectedLines.lowerBound == 3, second.selection().start == 5 else {
        throw WorkspaceIssue("분리된 뒷행으로 커서가 따라오지 않았습니다.")
    }
    second.undo(nil)
    try await eventuallyShared("분리된 행에서 입력 취소") { match(4, "단계") }
    second.redo(nil)
    try await eventuallyShared("분리된 행에서 입력 복구") { match(4, "단계 완료") }
    first.undo(nil)
    try await eventuallyShared("동료가 쓴 뒷부분을 보존하며 행 분할 취소") { match(3, "다음 단계 완료") }
    first.redo(nil)
    try await eventuallyShared("동료가 쓴 뒷부분을 보존하며 행 분할 복구") { match(4, "단계 완료") }
    first.setSelectedRange(NSRange(location: first.lines[3].start, length: 0))
    first.deleteBackward(nil)
    try host.saveCurrent()
    try await eventuallyShared("행 합치기 수신") { match(3, "다음 단계 완료") }
    guard second.selectedLines.lowerBound == 2, second.selection().start == 8 else {
        throw WorkspaceIssue("합쳐진 행으로 커서가 따라오지 않았습니다.")
    }
    second.undo(nil)
    try await eventuallyShared("합친 행에서 내 입력만 취소") { match(3, "다음 단계") }
    print("동시 행 분할·합치기 후 뒷행 편집과 커서, 실행 취소 보존 통과")
}
