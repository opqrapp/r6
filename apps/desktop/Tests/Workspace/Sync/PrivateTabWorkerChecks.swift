import Foundation

@MainActor
private func waitForTabSync(_ expected: () throws -> Bool) async throws {
    for _ in 0..<100 {
        if try expected() { return }
        try await Task.sleep(for: .milliseconds(80))
    }
    throw WorkspaceIssue("개인 탭 동기화 대기 시간 초과")
}

@MainActor
func checkPrivateWorker() async throws {
    let fixture = try SyncServerFixture()
    defer { fixture.cleanUp() }
    let first = try fixture.store("원본")
    _ = try SyncServerFixture.seed(directory: fixture.directory.appending(component: "server"),
                                   token: fixture.token, workspace: first.id)
    try fixture.start()
    let endpoint = try fixture.endpoint(first.id)
    _ = try first.create(.document, name: "일반", parent: nil)
    try first.enableSync(server: endpoint.binding.server, workspace: first.id, publish: true)
    try await WorkspaceSync(store: first, endpoint: endpoint).synchronize()
    let second = try fixture.store("기기2")
    try second.enableSync(server: endpoint.binding.server, workspace: first.id, publish: false)
    try await WorkspaceSync(store: second, endpoint: endpoint).synchronize()

    let a = PaneWorkspace(store: first)
    let b = PaneWorkspace(store: second)
    let id = try first.newPrivateTab().id
    let one = try first.privateTabStore()
    let two = try second.privateTabStore()
    let rows = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "원본")])]
    let rev = try one.save(id, revision: 1, rows: rows)
    try a.reloadPrivateEntries()
    defer { a.privateSync.stop(); b.privateSync.stop() }
    a.privateSync.start(endpoint: endpoint)
    try await waitForTabSync { try one.privateTabVersion(id).local == rev }
    b.privateSync.start(endpoint: endpoint)
    try await waitForTabSync { try two.privateRevision(id) != nil && two.load(id).rows == rows }
    b.privateSync.stop()
    let latest = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "오프라인")])]
    _ = try two.save(id, revision: 1, rows: latest)
    try await a.privateSync.close(id, force: true)
    b.privateSync.start(endpoint: endpoint)
    try await waitForTabSync { try two.privateRevision(id) == nil && two.entries().count == 1 }
    guard let copy = try two.entries().first, copy.id != id, try two.load(copy.id).rows[0].content == latest[0].content else {
        throw WorkspaceIssue("원격 종료와 미전송 입력 보존 실패")
    }
    let test = try first.newPrivateTab()
    a.privateSync.wake()
    try await waitForTabSync { try one.privateTabVersion(test.id).remote == 1 }
    a.privateSync.stop()
    let client = try one.privateTabClient()
    try await endpoint.updatePrivateTab(test.id, clientID: client, base: 1, action: .seal)
    _ = try first.promotePrivateTab(test.id, revision: 1, name: "종료 직전", tracking: [])
    a.privateSync.start(endpoint: endpoint)
    try await waitForTabSync { try one.privateRevision(test.id) == nil && one.privateTabVersions()[test.id] == nil }
    guard try await !endpoint.privateTabIndex(clientID: client, open: []).contains(where: { $0.id == test.id }) else {
        throw WorkspaceIssue("저장 후 종료 재시도 실패")
    }
    print("개인 탭 백그라운드 시작·정지, 다른 기기에서 종료한 후 별도 사본 보존, 저장 후 강제 종료 복구 통과")
}

@MainActor
func checkOutgoingDrafts(_ sender: PrivateTabTransfer) async throws {
    let outgoing = WorkspaceOutgoing()
    guard let space = sender.space as? PaneWorkspace else { throw SyncFailure.invalid }
    let workspace = space.store
    try space.sync.prepare()
    defer { outgoing.cancelAll(); space.sync.stop() }
    func leave() throws {
        space.lease = try WorkspaceLease(url: workspace.url)
        try space.sync.authorize(sender.endpoint)
        try outgoing.leave(space) { _ in preconditionFailure("초안 전송 권한 오류") }
        space.lease = nil
        guard !space.sync.running else { throw SyncFailure.invalid }
    }

    // The last draft closes in a window whose remaining tabs belong to a different workspace.
    let draft = try workspace.newPrivateTab()
    try await sender.reconcile(draft.id, head: nil)
    try sender.store.queuePrivateClose(draft.id, action: .close)
    guard try workspace.pendingSync() == nil, try sender.store.draftFolder()?.pending == false else {
        throw SyncFailure.invalid
    }
    try leave()
    outgoing.cancel(path: workspace.url.path)
    guard try sender.store.privateTabVersion(draft.id).pendingClose else { throw SyncFailure.invalid }
    try leave()
    try await waitForTabSync { try sender.store.privateTabVersions()[draft.id] == nil }
    guard try await sender.endpoint.privateTabIndex(clientID: sender.client, open: []).isEmpty else {
        throw SyncFailure.invalid
    }

    // Saving and immediately closing the last personal tab must upload the retained document.
    let kept = try workspace.newPrivateTab()
    let saved = try workspace.saveDraft(kept.id, revision: kept.revision)
    try leave()
    try await waitForTabSync { try sender.store.privateTabVersion(kept.id).local == saved }
    let snapshot = try await sender.endpoint.privateTabContent(kept.id)
    guard snapshot.isSaved, snapshot.name == kept.name else { throw SyncFailure.invalid }

    // A folder deletion and a regular edit must both finish under the same package lease.
    let next = try workspace.newPrivateTab()
    try await sender.reconcile(next.id, head: nil)
    guard let folder = next.parent else { throw SyncFailure.invalid }
    try workspace.deleteDraftFolder(workspace.draftFolderContents(folder))
    _ = try workspace.create(.document, name: "전환 중 편집", parent: nil)
    try leave()
    try await waitForTabSync {
        try workspace.pendingSync() == nil && sender.store.privateTabVersions()[next.id] == nil &&
            sender.store.privateTabVersions()[kept.id] == nil && sender.store.draftFolder()?.pending == false
    }
    let final = try await sender.endpoint.privateTabListing(clientID: sender.client, open: [], folder: nil)
    guard final.tabs.isEmpty, final.folder?.deleted == true, final.folder?.id == folder else { throw SyncFailure.invalid }
    _ = try WorkspaceLease(url: workspace.url)
    print("공간 전환 중 초안 닫기 취소·재시도, 폴더 삭제와 일반 편집 동시 전송 통과")
}
