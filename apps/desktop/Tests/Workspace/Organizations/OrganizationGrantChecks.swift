import AppKit

@MainActor
func checkPausedGrant(_ app: WorkspaceApplication, library: WorkspaceLibrary,
                      peer: WorkspaceLibrary, scope: ShareScope, group: String) async throws {
    let owner = peer.api
    guard let choice = library.choices.first(where: { $0.id == scope.workspace }) else { throw SyncFailure.invalid }
    try await app.present(library.openChoice(choice), library: library)
    await app.catalogRefresh?.value
    guard let guest = app.windows.first(where: { $0.remoteID == choice.id }), !guest.canEdit else {
        throw SyncFailure.invalid
    }
    defer { guest.close() }
    guest.syncUI.pause()
    for role in [CollaborationRole.editor, .viewer] {
        _ = try await owner.share(scope, with: library.profile.email, as: role, existing: library.api.userID)
        if role == .editor {
            _ = try await library.verifiedWorkspace(choice.id)
        } else {
            // The server confirmed a downgrade, but the background refresh cannot write its index.
            let root = guest.store.url.deletingLastPathComponent().deletingLastPathComponent()
            let link = root.appending(component: "백그라운드 목록 저장 실패")
            try FileManager.default.linkItem(at: root.appending(component: "copies.json"), to: link)
            app.refreshExplorer(library, background: true)
            await app.catalogRefresh?.value
            try FileManager.default.removeItem(at: link)
        }
        let allowed = role == .editor
        guard guest.syncUI.paused, guest.editor?.isEditable == allowed, guest.syncUI.comments.canPost == allowed else {
            throw WorkspaceIssue("다른 창에서 확인한 권한이 일시 정지한 창에 반영되지 않았습니다.")
        }
    }
    // Verifying a different space after joining must also update the paused viewer.
    let second = try await peer.create(name: "함께 공유한 공간", organizationID: group)
    let endpoint = try SyncEndpoint(api: owner, binding: second.binding)
    try await WorkspaceSync(store: second.store, endpoint: endpoint).synchronize()
    let extra = ShareScope(workspace: second.binding.workspace, document: nil)
    _ = try await owner.share(extra, with: library.profile.email, as: .viewer)
    try await library.refresh()
    guard library.profile.organizationsByID[group]?.role == "guest", !guest.canEdit else {
        throw SyncFailure.invalid
    }
    _ = try await owner.addOrganizationMember(library.profile.email, to: group)
    let remote = try await library.verifiedWorkspace(extra.workspace, restoreAccess: false)
    let offline = try WorkspaceLibrary(api: library.api, profile: library.profile, offline: true)
    guard remote.inherited == true, library.profile.organizationsByID[group]?.role == "member",
          guest.syncUI.paused, guest.canEdit, guest.syncUI.comments.canPost,
          offline.choices.first(where: { $0.id == choice.id })?.copy?.access == remote.access else {
        throw WorkspaceIssue("조직 참여 직후 기존 공유 공간에서 편집할 수 없습니다.")
    }
    let published = try await owner.workspace(extra.workspace)
    _ = try await owner.updateWorkspace(published, deleted: true)
    print("일시 정지한 편집 창의 문서·댓글 권한 변경과 조직 참여 직후 다른 공간에서 확인한 권한 반영 통과")
}
