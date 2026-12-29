import AppKit

/// The two publishing stores belong to other devices. Finding a passage must
/// not create an editable copy until the user chooses that result.
@MainActor
func checkFindSync() async throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let directory = fixture.directory.appending(component: "server")
    let owner = try fixture.store("문서 소유자")
    let otherDevice = try fixture.store("다른 기기")
    let token = UUID().uuidString
    let first = try SyncServerFixture.seed(directory: directory, token: fixture.token, workspace: owner.id)
    let second = try SyncServerFixture.seed(directory: directory, token: token, workspace: otherDevice.id, account: "B")
    try fixture.start()
    let server = "http://" + fixture.address
    let host = AccountAPI(server: server, userID: first.userID, sessionToken: fixture.token)
    let reader = AccountAPI(server: server, userID: second.userID, sessionToken: token)
    let library = try WorkspaceLibrary(api: reader, profile: second, offline: false, applicationSupport: fixture.directory)
    let current = try await library.create(name: "작업 중", organizationID: second.personalOrganizationID)

    func row(_ text: String) -> WorkspaceRow {
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: text)])
    }
    func publish(_ store: WorkspaceStore, _ account: AccountProfile, _ api: AccountAPI) async throws -> SyncEndpoint {
        let binding = WorkspaceAccount(userID: account.userID, organizationID: account.personalOrganizationID,
                                       localOnly: false)
        try store.enableSync(server: server, workspace: store.id, publish: true, account: binding)
        let endpoint = try SyncEndpoint(server: server, workspace: store.id, token: api.sessionToken, account: binding)
        try await WorkspaceSync(store: store, endpoint: endpoint).synchronize()
        return endpoint
    }

    let hidden = try owner.create(.folder, name: "비공개 폴더", parent: nil)
    let sharedRow = row("공동 작업")
    let shared = try owner.create(.document, name: "협업", parent: hidden.id, rows: [sharedRow])
    _ = try owner.create(.document, name: "비공개 문서", parent: nil, rows: [row("비공개 본문")])
    let sender = try await publish(owner, first, host)
    let thread = UUID().uuidString
    let reply = UUID().uuidString
    let anchor = CommentAnchor(segments: [
        CommentSegment(rowID: sharedRow.id, start: 0, quote: "공동", prefix: "", suffix: " 작업"),
    ])
    _ = try await sender.submitComment(.init(id: thread, threadID: thread, documentID: shared.id,
                                             anchor: anchor, body: "공동 질문"))
    _ = try await sender.submitComment(.init(id: reply, threadID: thread, documentID: shared.id, body: "공동 답글"))
    let scope = ShareScope(workspace: owner.id, document: shared.id)
    let members = try await host.share(scope, with: second.email, as: .viewer)

    // Cross a page boundary and pick the second occurrence in a different space.
    let target = row("예산 검토 · 예산 확정")
    let document = try otherDevice.create(.document, name: "예산안", parent: nil, rows: [target])
    let more = (0..<1000).map { row("자료 \($0)") }
    _ = try otherDevice.create(.document, name: "기록", parent: nil, rows: more)
    let publisher = try await publish(otherDevice, second, reader)
    try await library.refresh()
    guard let invitation = library.choices.first(where: { $0.remote?.documentID == shared.id }),
          invitation.id != owner.id, invitation.copy == nil,
          let choice = library.choices.first(where: { $0.id == otherDevice.id }), choice.copy == nil,
          let member = members.first(where: { $0.userID == second.userID }) else { throw SyncFailure.invalid }

    let window = WorkspaceWindow(store: current.store)
    window.remoteID = current.binding.workspace
    window.lease = current.lease
    defer { window.stopFinding(); window.close() }
    try window.start()
    window.panel.configureExplorer(library: library, currentID: current.binding.workspace)
    let copies = library.copies
    var results: [FindItem]?
    window.startFinding { items, status in
        if status == nil { results = items }
    }
    for _ in 0..<200 where results == nil {
        try await Task.sleep(for: .milliseconds(50))
    }
    guard let results, library.copies == copies, window.store === current.store,
          results.filter({ $0.id.workspaceID == choice.id }).count == more.count + 1 else {
        throw WorkspaceIssue("미열람 공간의 찾기 결과를 끝까지 가져오지 못했습니다.")
    }
    let ordered = results.filter { $0.id.workspaceID == choice.id && $0.id.documentID != document.id }
    guard ordered.map(\.id.target) == more.map({ .row(id: $0.id, offset: 0) }) else {
        throw WorkspaceIssue("서버 검색 페이지를 합친 뒤 문서의 행 순서가 달라졌습니다.")
    }
    let invited = results.filter { $0.id.workspaceID == invitation.id }
    guard invited.count == 3, invited.allSatisfy({ $0.id.documentID == shared.id }),
          invited.filter({ $0.anchor == FindItem.Anchor(row: sharedRow.id, offset: 0) }).count == 2,
          invited.contains(where: { $0.text == "공동 작업" && $0.id.target == .row(id: sharedRow.id, offset: 0) }),
          invited.contains(where: { $0.text == "공동 질문" && $0.id.target == .comment(thread: thread, message: thread) }),
          invited.contains(where: { $0.text == "공동 답글" && $0.id.target == .comment(thread: thread, message: reply) }),
          !results.contains(where: { $0.path.contains("비공개") || $0.text.contains("비공개") }) else {
        throw WorkspaceIssue("문서 공유 범위와 댓글의 찾기 결과가 다릅니다.")
    }
    let hits = FindMatcher.search(results, query: "예산", options: FindOptions(), limit: 30).hits
    guard hits.count == 2, let hit = hits.last, hit.item.id.workspaceID == choice.id,
          hit.item.id.documentID == document.id, hit.occurrence == 1 else { throw SyncFailure.invalid }
    window.stopFinding()
    let opened = try await library.openChoice(choice)
    guard let initial = window.paneLayout.activeTab?.id, let editor = window.editor else { throw SyncFailure.invalid }
    window.keepTab(initial)
    let space = PaneWorkspace(opened, name: choice.name)
    try window.openDocument(document.id, in: space, preview: true)
    guard let preview = window.paneLayout.previewTabID, window.paneLayout.tabIDs == [initial, preview],
          try window.revealFindHit(hit), window.paneLayout.previewTabID == nil,
          window.editor?.findRanges == [NSRange(location: 8, length: 2)] else {
        throw WorkspaceIssue("다른 공간의 검색 결과를 열 때 기존 탭이나 두 번째 일치 위치를 잃었습니다.")
    }
    window.performPaneAction(.selectTab(initial))
    guard window.store === current.store, window.editor === editor,
          window.paneLayout.tabIDs == [initial, preview] else {
        throw WorkspaceIssue("검색 결과에서 원래 탭으로 돌아오며 편집기나 탭이 바뀌었습니다.")
    }

    // Only an explicit workspace switch restores the destination's own layout.
    try window.changeWorkspace(to: opened, entry: document, name: choice.name, leaving: {}, configure: {})
    guard window.paneLayout.tabIDs == [preview], try window.revealFindHit(hit), window.currentID == document.id,
          window.editor?.findRanges == [NSRange(location: 8, length: 2)] else {
        throw WorkspaceIssue("미열람 공간으로 전환한 뒤 두 번째 구절을 찾지 못했습니다.")
    }

    let source = try FindSource(choice: library.currentChoice(choice), library: library)
    let saved = try await source.local(editing: nil)
    guard saved.version != nil, try await source.remote(ifChangedSince: saved.version) == nil else {
        throw WorkspaceIssue("같은 판의 찾기 본문을 중복해서 받았습니다.")
    }
    let prior = try opened.store.load(document.id)
    _ = try opened.store.save(document.id, revision: prior.revision, rows: [row("미전송 수정")])
    _ = try otherDevice.create(.document, name: "추가", parent: nil, rows: [row("다른 기기의 새 글")])
    try await WorkspaceSync(store: otherDevice, endpoint: publisher).synchronize()
    let local = try await source.local(editing: nil)
    let merged = local.merging(try await source.remote(ifChangedSince: local.version))
    guard merged.contains(where: { $0.text == "미전송 수정" }),
          merged.contains(where: { $0.text == "다른 기기의 새 글" }),
          !merged.contains(where: { $0.text.contains("예산") }) else {
        throw WorkspaceIssue("미전송 수정과 다른 기기의 변경을 함께 찾지 못했습니다.")
    }
    let revoked = try FindSource(choice: invitation, library: library)
    _ = try await host.remove(member, from: scope)
    do {
        _ = try await revoked.remote(ifChangedSince: nil)
        throw WorkspaceIssue("회수된 문서의 본문을 찾기에 다시 가져왔습니다.")
    } catch SyncFailure.rejected(404) {}
    print("미열람 공간 찾기와 전환, 문서 단독 공유와 댓글·답글, 미전송 수정과 권한 회수 통과")
}
