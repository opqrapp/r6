import AppKit

/// A direct editor and an organization member have the same editing role.
/// An open window must still notice when its source of access changes.
@MainActor
func checkOrganizationPresence(_ opened: OpenWorkspace, owner: WorkspaceLibrary,
                               other: WorkspaceLibrary) async throws {
    let scope = ShareScope(workspace: opened.binding.workspace, document: nil)
    guard let group = opened.binding.account?.organizationID else { throw SyncFailure.invalid }
    _ = try await owner.api.share(scope, with: other.profile.email, as: .editor)
    try await other.refresh()
    guard let choice = other.choices.first(where: { $0.id == scope.workspace }),
          choice.sharedAccess?.role == .editor else { throw SyncFailure.invalid }
    let copy = try await other.openChoice(choice)
    try await checkRoleDuringRefresh(other, workspace: choice.id)
    guard let document = try copy.store.entries().first(where: { $0.kind == .document }) else {
        throw SyncFailure.invalid
    }
    let window = try collaborationWindow(copy, library: other, document: document.id)
    defer { window.close() }
    guard window.collaboration.access?.isDirectShare == true else { throw SyncFailure.invalid }

    _ = try await owner.api.addOrganizationMember(other.profile.email, to: group)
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
