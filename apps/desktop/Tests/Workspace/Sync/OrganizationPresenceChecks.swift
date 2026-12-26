import AppKit

/// A direct editor and an organization member have the same editing role.
/// An open window must still notice when its source of access changes.
@MainActor
func checkOrganizationPresence(_ opened: OpenWorkspace, owner: WorkspaceLibrary,
                               other: WorkspaceLibrary) async throws {
    try checkOverlappingWorkspaceRequests()
    let scope = ShareScope(workspace: opened.binding.workspace, document: nil)
    guard let group = opened.binding.account?.organizationID else { throw SyncFailure.invalid }
    _ = try await owner.api.share(scope, with: other.profile.email, as: .editor)
    try await other.refresh()
    guard let choice = other.choices.first(where: { $0.id == scope.workspace }),
          choice.sharedAccess?.role == .editor else { throw SyncFailure.invalid }
    let copy = try await other.openChoice(choice)
    try await checkRejoinedTransfer(opened, owner: owner.api, copy: copy, guest: other)
    try await checkCachedGrants(other, owner: owner.api, scope: scope)
    try await checkRoleDuringRefresh(other, workspace: choice.id)
    guard let document = try copy.store.entries().first(where: { $0.kind == .document }) else {
        throw SyncFailure.invalid
    }
    let window = try collaborationWindow(copy, library: other, document: document.id)
    defer { window.close() }
    guard window.collaboration.access?.isDirectShare == true else { throw SyncFailure.invalid }

    try await joinDuringRefresh(other, owner: owner.api, group: group, workspace: choice.id)
    try await eventuallyShared("열린 창에서 조직 멤버 권한으로 전환") {
        window.collaboration.access?.inherited == true && window.canEdit
    }
    try await other.refresh()
    let offline = try WorkspaceLibrary(api: other.api, profile: other.profile, offline: true)
    guard let cached = offline.choices.first(where: { $0.id == choice.id }),
          cached.sharedAccess == nil, cached.copy?.access == window.collaboration.access else {
        throw WorkspaceIssue("조직 참여 뒤 기존 공유 권한이 남았습니다.")
    }

    var revoked = false
    window.syncUI.onAccessFailure = { failure in
        if case .rejected(404) = failure {
            revoked = true
            window.syncUI.stop()
        }
    }
    defer { window.syncUI.onAccessFailure = nil }
    _ = try await owner.api.removeOrganizationMember(other.api.userID, from: group)
    try await eventuallyShared("조직에서 내보낸 멤버의 열린 창 접근 종료") { revoked }
    try await other.refresh()
    guard other.choices.allSatisfy({ $0.organizationID != group }) else { throw SyncFailure.invalid }
    print("열린 창의 직접 공유에서 조직 권한 전환과 멤버 제거에 따른 접근 종료 통과")
}

@MainActor
private func joinDuringRefresh(_ guest: WorkspaceLibrary, owner: AccountAPI,
                               group: String, workspace: String) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var api = guest.api
    var roles: [String] = []
    api.onProfile = { _, profile in
        guard let role = profile.organizationsByID[group]?.role else { throw SyncFailure.invalid }
        roles.append(role)
        if roles.count == 1 {
            _ = try await owner.addOrganizationMember(profile.email, to: group)
        }
    }
    let library = try WorkspaceLibrary(api: api, profile: guest.profile, offline: false, applicationSupport: root)
    try await library.refresh()
    guard roles == ["guest", "member"],
          library.choices.first(where: { $0.id == workspace })?.remote?.inherited == true else {
        throw WorkspaceIssue("프로필과 목록 조회 사이에 가입한 조직의 공간이 사라졌습니다.")
    }
    print("프로필과 워크스페이스 목록 조회 사이에 조직 가입 시 권한 전환 통과")
}

@MainActor
private func checkOverlappingWorkspaceRequests() throws {
    let checks = WorkspaceAccessChecks()
    let beforeLeaving = checks.begin("A")
    let duringAbsence = checks.begin("A")
    let other = checks.begin("B")
    checks.confirm(["A"], through: beforeLeaving)
    checks.finish(beforeLeaving)
    // An earlier success or a later request for B cannot supersede a genuine removal.
    guard checks.isCurrent(duringAbsence) else { throw SyncFailure.invalid }
    let rejoined = checks.begin("A")
    let nextRemoval = checks.begin("A")
    checks.confirm(["A"], through: rejoined)
    checks.finish(rejoined)
    guard !checks.isCurrent(duringAbsence), checks.isCurrent(other), checks.isCurrent(nextRemoval) else {
        throw WorkspaceIssue("재가입 확인 전의 접근 거부가 열린 창을 닫을 수 있습니다.")
    }
    let catalog = checks.latest
    let afterCatalog = checks.begin("B")
    checks.confirm(["B"], through: catalog)
    guard !checks.isCurrent(other), checks.isCurrent(afterCatalog), checks.isCurrent(nextRemoval) else {
        throw WorkspaceIssue("새 목록에서 다시 보이는 공간을 닫을 수 있습니다.")
    }
}

@MainActor
private func checkRejoinedTransfer(_ original: OpenWorkspace, owner: AccountAPI, copy: OpenWorkspace,
                                   guest: WorkspaceLibrary) async throws {
    let id = copy.binding.workspace
    var api = guest.api
    weak var loading: WorkspaceLibrary?
    var duringProfile: UInt64?
    api.onProfile = { _, _ in duringProfile = loading?.workspaceChecks.begin(id) }
    let library = try WorkspaceLibrary(api: api, profile: guest.profile, offline: false)
    loading = library
    try await library.refresh()
    guard let duringProfile, !library.workspaceChecks.isCurrent(duringProfile) else {
        throw WorkspaceIssue("프로필 조회 중에 시작한 요청보다 새 공간 목록을 우선해야 합니다.")
    }

    let document = try original.store.create(.document, name: "재가입 직후", parent: nil)
    let sender = try SyncEndpoint(api: owner, binding: original.binding)
    try await WorkspaceSync(store: original.store, endpoint: sender).synchronize()
    let checks = library.workspaceChecks
    let receiver = try SyncEndpoint(api: api, binding: copy.binding, accessChecks: checks)
    let sync = WorkspaceSync(store: copy.store, endpoint: receiver)
    var attempts = 0
    sync.willApply = { _, _ in
        attempts += 1
        if attempts == 1 {
            // The changes page arrived. A transfer from that page is still pending at rejoin.
            checks.confirm([id], through: checks.latest)
            throw SyncFailure.rejected(404)
        }
    }
    try await sync.synchronize()
    guard attempts == 2, try copy.store.entries().filter({ $0.id == document.id }).count == 1,
          try copy.store.syncCursor() == original.store.syncCursor() else {
        throw WorkspaceIssue("재가입 후 이전 순번부터 변경을 한 번만 반영해야 합니다.")
    }
    print("목록 갱신과 문서 수신 중 재가입, 이전 접근 거부 뒤 같은 순번부터 복구 통과")
}

@MainActor
private func checkCachedGrants(_ guest: WorkspaceLibrary, owner: AccountAPI, scope: ShareScope) async throws {
    let id = scope.workspace
    guard let remote = guest.available.first(where: { $0.id == id }) else { throw SyncFailure.invalid }
    let backup = try await guest.download(remote, to: guest.destination("비교용 사본"))
    func grant(_ role: CollaborationRole) async throws {
        _ = try await owner.share(scope, with: guest.profile.email, as: role, existing: guest.api.userID)
    }
    func cached() throws -> [WorkspaceCopy] {
        let offline = try WorkspaceLibrary(api: guest.api, profile: guest.profile, offline: true)
        return offline.copies.filter { $0.remoteID == id }
    }
    func checkViewer() throws {
        let copies = try cached()
        guard copies.count == 2, copies.allSatisfy({ $0.access?.role == .viewer }) else {
            throw WorkspaceIssue("주 사본과 비교용 사본에 같은 열람 권한이 저장되지 않았습니다.")
        }
    }

    try await grant(.viewer)
    _ = try await guest.verifiedWorkspace(id)
    try checkViewer()
    let root = backup.store.url.deletingLastPathComponent().deletingLastPathComponent()
    let index = root.appending(component: "copies.json")
    let link = root.appending(component: "목록 저장 실패")
    for live in [false, true] {
        try await grant(.editor)
        try await guest.refresh()
        try await grant(.viewer)
        // A linked index fails the storage check even when tests run as a privileged user.
        try FileManager.default.linkItem(at: index, to: link)
        do {
            if live {
                guard let access = try await guest.api.workspace(id).access else { throw SyncFailure.invalid }
                try guest.changeAccess(access, for: id)
            } else {
                try await guest.refresh()
            }
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
        try FileManager.default.removeItem(at: link)
        guard try cached().isEmpty, guest.access(for: backup.binding, at: backup.store.url)?.role == .viewer else {
            throw WorkspaceIssue("목록 저장 실패 뒤 이전 편집 권한이 남았습니다.")
        }
        try await guest.refresh()
        try checkViewer()
    }
    try await grant(.editor)
    try await guest.refresh()
    print("주 사본·비교용 사본의 권한 변경과 목록 저장 실패 후 안전한 복원 통과")
}

@MainActor
private func checkRoleDuringRefresh(_ guest: WorkspaceLibrary, workspace: String) async throws {
    var api = guest.api
    weak var pending: WorkspaceLibrary?
    let viewer = CollaborationAccess(role: .viewer, documentID: nil)
    api.onProfile = { _, _ in
        try pending?.changeAccess(viewer, for: workspace)
        pending = nil
    }
    let library = try WorkspaceLibrary(api: api, profile: guest.profile, offline: false)
    try await library.refresh()
    guard library.choices.first?.sharedAccess?.role == .editor else { throw SyncFailure.invalid }
    pending = library
    try await library.refresh()
    let offline = try WorkspaceLibrary(api: guest.api, profile: guest.profile, offline: true)
    guard library.choices.first?.sharedAccess == viewer, offline.choices.first?.sharedAccess == viewer else {
        throw WorkspaceIssue("새로 고침 도중 받은 보기 전용 권한이 이전 편집 권한으로 덮어써졌습니다.")
    }
    try await library.refresh()
    guard library.choices.first?.sharedAccess?.role == .editor else { throw SyncFailure.invalid }
}
