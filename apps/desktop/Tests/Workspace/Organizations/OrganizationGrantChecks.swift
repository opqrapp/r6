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
    let members = try await owner.share(extra, with: library.profile.email, as: .viewer)
    try await library.refresh()
    guard library.profile.organizationsByID[group]?.role == "guest", !guest.canEdit,
          let member = members.first(where: { $0.userID == library.api.userID }),
          let document = try second.store.entries().first?.id,
          let link = try await owner.workspace(extra.workspace).link(to: document) else {
        throw SyncFailure.invalid
    }
    // Even if the link is no longer valid, the same lookup can change a paused editor's grant.
    _ = try await owner.share(scope, with: library.profile.email, as: .editor, existing: library.api.userID)
    _ = try await owner.remove(member, from: extra)
    try await checkDeniedLink(link, in: library)
    guard guest.syncUI.paused, guest.canEdit, guest.syncUI.comments.canPost else {
        throw WorkspaceIssue("링크 조회로 확인한 변경이 다른 창에 반영되지 않았습니다.")
    }
    _ = try await owner.share(scope, with: library.profile.email, as: .viewer, existing: library.api.userID)
    _ = try await owner.share(extra, with: library.profile.email, as: .viewer)
    guard try await library.resolve(link).id == extra.workspace, !guest.canEdit else { throw SyncFailure.invalid }
    _ = try await inviteAndJoin(owner, library.api, group: group)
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

@MainActor
func checkReinvitedLink(_ app: WorkspaceApplication, space: AccountWorkspace, peer: AccountAPI) async throws {
    guard let library = app.current, let owner = app.windows.first,
          let home = owner.remoteID, app.windows.count == 1 else { throw SyncFailure.invalid }
    _ = try await inviteAndJoin(peer, library.api, group: space.organizationID)
    app.refreshExplorer(library)
    await app.catalogRefresh?.value
    guard let choice = library.choices.first(where: { $0.id == space.id }) else { throw SyncFailure.invalid }
    owner.panel.onExplorerAction?(.open(choice))
    await app.operation?.value
    await app.catalogRefresh?.value
    guard owner.remoteID == space.id, let document = owner.currentID,
          let link = space.link(to: document), let url = URL(string: link.string) else { throw SyncFailure.invalid }
    owner.syncUI.pause()
    _ = try await peer.removeOrganizationMember(library.api.userID, from: space.organizationID)
    let scope = ShareScope(workspace: space.id, document: document)
    _ = try await peer.share(scope, with: library.profile.email, as: .viewer)

    // The lookup closes the last window and opens the same document with a new, restricted ID.
    app.application(NSApp, open: [url])
    await app.operation?.value
    await app.catalogRefresh?.value
    guard app.windows.count == 1, let viewer = app.windows.first, viewer !== owner,
          let id = viewer.remoteID, id != space.id, viewer.currentID == document, !viewer.canEdit,
          viewer.collaboration.access?.role == .viewer else {
        throw WorkspaceIssue("조직 탈퇴 후 다시 공유받은 문서 링크를 첫 시도에 열지 못했습니다.")
    }
    viewer.syncUI.pause()
    try await library.api.leaveShare(id)
    app.refreshExplorer(library)
    try await eventuallyShared("문서 공유 종료 후 개인 공간 열기") {
        app.operation == nil && app.windows.count == 1 && app.windows.first?.remoteID == home
    }
    await app.catalogRefresh?.value
    print("마지막 창에서 조직을 나간 뒤 다시 공유받은 문서 링크 열기 통과")
    try await checkJoiningFromSharedDocument(app, peer: peer, scope: scope, group: space.organizationID, home: home)
}
