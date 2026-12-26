import AppKit

@MainActor
func checkWorkspaceManagement(_ library: WorkspaceLibrary, sync: Bool, primary: WorkspaceStore) async throws {
    let org = library.profile.personalOrganizationID
    let opened = try await library.create(name: "나중에 만든 공간", organizationID: org)
    let id = opened.binding.workspace
    if sync {
        let endpoint = try SyncEndpoint(api: library.api, binding: opened.binding)
        try await WorkspaceSync(store: opened.store, endpoint: endpoint).synchronize()
    }
    try await library.refresh()
    guard let item = library.choices.first(where: { $0.remote?.id == id }),
          let remote = item.remote, !item.isDefault, item.copy?.localID == opened.store.id,
          library.choices.filter(\.isDefault).map({ $0.copy?.localID }) == [primary.id] else {
        throw WorkspaceIssue("현재 사본이 아닌 비교용 사본을 선택했습니다.")
    }
    let local = try opened.store.entries()
    let withoutLease = try await library.previewEntries(item, opened: nil)
    let active = try await library.previewEntries(item, opened: opened.store)
    guard local == withoutLease, local == active else { throw SyncFailure.invalid }
    try await checkPreviewCancellation(item, library: library, opened: opened)
    let name = "새 이름"
    let url = opened.store.url
    try await library.rename(remote, to: "  " + name + "  ")
    guard let renamed = library.available.first(where: { $0.id == id }),
          renamed.name == name, library.displayName(for: url) == name,
          try WorkspaceStore.connection(at: url) == opened.binding else { throw SyncFailure.invalid }
    let cached = try WorkspaceLibrary(api: library.api, profile: library.profile, offline: true)
    guard cached.displayName(for: url) == name,
          try await cached.previewEntries(item, opened: nil) == local else { throw SyncFailure.invalid }

    try await library.moveToTrash(renamed)
    guard library.choices.allSatisfy({ $0.copy?.remoteID != id }),
          try WorkspaceStore.connection(at: url) == opened.binding else { throw SyncFailure.invalid }
    let offline = try WorkspaceLibrary(api: library.api, profile: library.profile, offline: true)
    guard !offline.copies.contains(where: { $0.remoteID == id }) else { throw SyncFailure.invalid }
    try await library.refresh()
    guard let deleted = library.trash.first(where: { $0.id == id }) else { throw SyncFailure.invalid }
    try await library.restore(deleted)
    guard library.trash.isEmpty, library.displayName(for: url) == name,
          library.choices.contains(where: { $0.remote?.id == id && $0.copy?.localID == opened.store.id })
    else { throw SyncFailure.invalid }
    print("공간 선택·이름 변경·휴지통·오프라인 접근 차단·원래 사본 복원 통과")
}

@MainActor
func checkPendingRegistration(_ library: WorkspaceLibrary, request: String,
                              registered: AccountWorkspace) async throws {
    let store = try WorkspaceStore(url: library.destination(registered.name), create: true)
    _ = try store.create(.document, name: "제목 없음", parent: nil)
    // Simulate a lost registration response before the local package was bound.
    let pending = WorkspaceCopy(name: registered.name, path: store.url.path, localID: store.id,
                                organizationID: registered.organizationID, requestID: request)
    try library.remember(pending)
    guard let item = library.choices.first(where: { $0.copy?.requestID == request }),
          let copy = item.copy, copy.remoteID == nil else { throw SyncFailure.invalid }
    do {
        _ = try await library.previewEntries(item, opened: nil)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    guard try WorkspaceStore.connection(at: store.url) == nil else { throw SyncFailure.invalid }
    do {
        let resumed = try await library.openChoice(item)
        guard resumed.binding.workspace == registered.id,
              library.choices.filter({ $0.copy?.remoteID == registered.id }).count == 1 else {
            throw WorkspaceIssue("등록 재시도 중 공간이 중복되었습니다.")
        }
    }
    // A crash after binding can leave the index at its pre-registration state.
    let payload = try store.pendingSync()
    try library.remember(copy)
    let replay = try await library.openChoice(item)
    guard replay.binding.workspace == registered.id, try replay.store.pendingSync() == payload else {
        throw WorkspaceIssue("목록을 복구하면서 최초 게시 작업이 바뀌었습니다.")
    }
    try await checkReplacedRegistration(library, binding: replay.binding)
}

@MainActor
private func checkReplacedRegistration(_ library: WorkspaceLibrary, binding: SyncBinding) async throws {
    let group = try await library.api.createOrganization(name: "등록 취소")
    try await library.refresh()
    let store = try WorkspaceStore(url: library.destination("교체한 공간"), create: true)
    func reject(_ localID: String) async throws {
        let pending = WorkspaceCopy(name: store.name, path: store.url.path, localID: localID,
                                    organizationID: group.id, requestID: UUID().uuidString)
        do {
            _ = try await library.resume(pending)
            throw SyncFailure.invalid
        } catch WorkspaceStoreError.conflict {}
    }
    try await reject(UUID().uuidString)
    try store.enableSync(server: binding.server, workspace: binding.workspace, publish: false, account: binding.account)
    try await reject(store.id)
    // Unpublished registrations may be absent from the list, but still prevent deletion.
    guard try await library.api.workspaces(organizationID: group.id).isEmpty else { throw SyncFailure.invalid }
    try await library.api.deleteOrganization(group.id)
    try await library.refresh()
    print("등록 전 사본 ID·조직 불일치 거절 및 미게시 공간 없이 조직 삭제 통과")
}

@MainActor
private func checkPreviewCancellation(_ item: WorkspaceChoice, library: WorkspaceLibrary,
                                      opened: OpenWorkspace) async throws {
    let previews = WorkspacePreviews()
    let sidebar = WorkspaceSidebar(name: "탐색기")
    guard let active = library.choices.first(where: { $0.isDefault }) else { throw SyncFailure.invalid }
    sidebar.configure(profile: library.profile, choices: [item, active], currentID: active.id, offline: false)
    guard let group = visibleExplorerSpace(sidebar.tree, id: item.id) else { throw SyncFailure.invalid }
    sidebar.onExpand = { [weak sidebar] choice in
        guard let sidebar else { return }
        previews.expand(choice, library: library, sidebar: sidebar, opened: opened.store)
    }
    sidebar.onCollapse = { previews.collapse($0) }
    sidebar.tree.expandItem(group)
    sidebar.tree.collapseItem(group)
    await Task.yield()
    guard group.items.isEmpty else { throw SyncFailure.invalid }
    sidebar.tree.expandItem(group)
    previews.cancelAll()
    await Task.yield()
    guard group.items.isEmpty else { throw SyncFailure.invalid }
    previews.expand(item, library: library, sidebar: sidebar, opened: opened.store)
    for _ in 0..<100 {
        if !group.items.isEmpty { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    guard group.items.count == (try opened.store.entries()).count else {
        throw WorkspaceIssue("접었다 펼친 공간의 문서 목록을 불러오지 못했습니다.")
    }
}
