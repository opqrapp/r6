import AppKit

@MainActor
func checkWorktreeCredentials(library: WorkspaceLibrary, directory: URL) async throws {
    guard let profile = WorktreeProfile.current, let server = profile.server else { throw SyncFailure.invalid }
    let firstAPI = library.api
    let firstOrg = library.profile.personalOrganizationID
    let otherToken = UUID().uuidString
    let second = try SyncServerFixture.seed(directory: directory, token: otherToken, account: "B")
    let secondAPI = AccountAPI(server: server.address, userID: second.userID, sessionToken: otherToken)
    let invitee = try WorkspaceLibrary(api: secondAPI, profile: second, offline: false)
    try await invitee.refresh()
    guard invitee.copies.isEmpty, second.userID != firstAPI.userID, invitee.available.isEmpty,
          second.personalOrganizationID != firstOrg else { throw SyncFailure.invalid }
    let request = UUID().uuidString
    let item = try await firstAPI.register(organizationID: firstOrg, name: "등록 복구", requestID: request)
    let replay = try await firstAPI.register(organizationID: firstOrg, name: "등록 복구", requestID: request)
    guard item == replay, !item.published else { throw SyncFailure.invalid }
    do {
        _ = try await secondAPI.workspace(item.id)
        throw SyncFailure.invalid
    } catch AccountError.notFound {}
    let forged = AccountAPI(server: server.address, userID: second.userID, sessionToken: server.token)
    do {
        _ = try await forged.me()
        throw SyncFailure.invalid
    } catch AccountError.authentication {}

    var opened: OpenWorkspace? = try await library.create(name: "시험 공간", organizationID: firstOrg)
    guard let copy = library.copies.first, let store = opened?.store,
          let home = library.personalDefault?.copy, let homeID = home.remoteID, home.localID != copy.localID,
          let doc = try store.entries().first else { throw SyncFailure.invalid }
    let window = WorkspaceWindow(store: store)
    try window.start()
    precondition(window.window?.title.contains(profile.name) == true)
    precondition(window.syncUI.button.isEnabled == profile.isSync)
    window.close()
    opened = nil
    try await library.refresh()
    guard library.choices.contains(where: { $0.copy == copy }) else { throw SyncFailure.invalid }
    if profile.isSync {
        guard library.available.map(\.id) == [homeID] else { throw SyncFailure.invalid }
    } else {
        guard library.available.contains(where: { $0.id == copy.remoteID && !$0.published }) else {
            throw SyncFailure.invalid
        }
    }
    do {
        _ = try await invitee.open(store.url, confirm: { _ in true })
        throw SyncFailure.invalid
    } catch AccountError.notFound {}
    let restored = try await library.resume(copy)
    guard restored.binding.account?.userID == firstAPI.userID,
          restored.binding.account?.organizationID == firstOrg else { throw SyncFailure.invalid }
    if profile.isSync {
        let endpoint = try SyncEndpoint(api: firstAPI, binding: restored.binding)
        let sender = WorkspaceSync(store: restored.store, endpoint: endpoint)
        try await sender.synchronize()
        try await library.refresh()
        try await invitee.refresh()
        guard library.available.count == 2, invitee.available.isEmpty,
              let published = library.available.first(where: { $0.id == restored.binding.workspace }) else {
            throw SyncFailure.invalid
        }
        library.revoke(published.id)
        let offline = try WorkspaceLibrary(api: firstAPI, profile: library.profile, offline: true)
        guard library.available.map(\.id) == [homeID], library.copies == [home], offline.copies == [home] else {
            throw SyncFailure.invalid
        }
        try await library.refresh()
        guard library.copies == [copy, home] else { throw SyncFailure.invalid }
        let target = try library.destination("사본")
        let downloaded = try await library.download(published, to: target)
        guard downloaded.store.id != store.id, downloaded.binding == restored.binding,
              library.choices.count == 2, library.choices.first(where: { $0.id == published.id })?.copy == copy else {
            throw SyncFailure.invalid
        }
        try await checkWorktreeResume(downloaded.store, sender: sender, document: doc.id)
    } else {
        guard try restored.store.pendingSync() == nil, restored.binding.account?.localOnly == true else {
            throw SyncFailure.invalid
        }
    }
    try await checkPendingRegistration(library, request: request, registered: item)
    try await checkDefaultCopy(invitee, sync: profile.isSync)
    if profile.isSync { try await checkSharedComments(owner: library, invitee: invitee) }
    try await secondAPI.logout()
    do {
        _ = try await secondAPI.me()
        throw SyncFailure.invalid
    } catch AccountError.authentication {}
    print("두 계정의 개인 조직·목록·로컬 사본 격리와 등록 재시도·로그아웃 통과")
}

@MainActor
private func checkDefaultCopy(_ library: WorkspaceLibrary, sync: Bool) async throws {
    let profile = library.profile
    let org = profile.personalOrganizationID
    let api = library.api
    let remote = try await api.defaultWorkspace(organizationID: org)
    guard library.copies.isEmpty, remote.published == sync, remote.name == "내 작업 공간" else { throw SyncFailure.invalid }
    if sync {
        try await library.refresh()
        guard let remoteOnly = library.choices.first(where: { $0.id == remote.id }),
              remoteOnly.copy == nil else { throw SyncFailure.invalid }
        let preview = try await library.previewEntries(remoteOnly, opened: nil)
        guard preview.count == 1, preview.first?.name == "제목 없음", library.copies.isEmpty else {
            throw WorkspaceIssue("목록을 펼치는 동안 본문 사본을 저장했습니다.")
        }
    }
    let primary = try await library.openDefault().store
    guard let document = try primary.entries().first, document.name == "제목 없음",
          let folder = try primary.existingPrivateTabStore()?.draftFolder(), folder.name == "초안", !folder.deleted,
          try WorkspaceStore.connection(at: primary.url)?.workspace == remote.id else { throw SyncFailure.invalid }
    if sync {
        let copy = try await library.download(remote, to: library.destination("비교용 사본"))
        guard copy.store.id != primary.id, try copy.store.existingPrivateTabStore()?.draftFolder() == nil else {
            throw SyncFailure.invalid
        }
    }
    try await checkWorkspaceManagement(library, sync: sync, primary: primary)
    guard library.copies.first?.localID != primary.id else { throw SyncFailure.invalid }
    for offline in [true, false] {
        let fresh = try WorkspaceLibrary(api: api, profile: profile, offline: offline)
        let opened = try await fresh.openDefault()
        guard opened.store.id == primary.id, opened.binding.workspace == remote.id,
              try opened.store.existingPrivateTabStore()?.draftFolder()?.id == folder.id,
              try opened.store.entries().first?.id == document.id else {
            throw WorkspaceIssue("최근에 연 다른 공간이나 비교용 사본이 기본 공간을 대신했습니다.")
        }
        if sync && offline {
            // The connection can return before the next catalog refresh.
            let verified = try await fresh.verifiedWorkspace(remote.id)
            let restored = try await fresh.download(verified, to: fresh.destination("재연결 후 비교용"))
            guard restored.store.id != primary.id, restored.binding == opened.binding,
                  try restored.store.entries() == primary.entries(),
                  fresh.choices.first(where: { $0.id == remote.id })?.copy?.localID == primary.id else {
                throw WorkspaceIssue("재연결 후 서버판이 열리지 않거나 기본 사본이 바뀌었습니다.")
            }
            print("오프라인에서 재연결 직후 서버판 따로 가져오기 통과")
        }
    }
    print("기본 공간 첫 수신과 온라인·오프라인에서 같은 사본 복원 통과")
}
