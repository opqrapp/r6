import Foundation

@MainActor
func checkOrganizationManagement(owner: WorkspaceLibrary, directory: URL) async throws {
    let token = UUID().uuidString
    let profile = try SyncServerFixture.seed(directory: directory, token: token, account: "OrganizationMember")
    let api = AccountAPI(server: owner.api.server, userID: profile.userID, sessionToken: token)
    let other = try WorkspaceLibrary(api: api, profile: profile, offline: false)
    let personal = owner.profile.personalOrganizationID
    let admin = OrganizationMember(userID: owner.api.userID, email: owner.profile.email, role: "admin")
    let member = OrganizationMember(userID: profile.userID, email: profile.email, role: "member")
    guard try await owner.api.organizationMembers(personal) == [admin] else { throw SyncFailure.invalid }
    try await expectOrganizationIssue { try await owner.api.deleteOrganization(personal) }
    try await expectOrganizationIssue { _ = try await owner.api.addOrganizationMember(member.email, to: personal) }
    try await expectOrganizationIssue { _ = try await owner.api.createOrganization(name: " ") }

    let group = try await owner.api.createOrganization(name: "  공동 연구  ".decomposedStringWithCanonicalMapping)
    try await owner.refresh()
    guard group.name == "공동 연구", group.role == "admin", owner.profile.organizations.contains(group) else {
        throw WorkspaceIssue("새 조직의 관리자 권한이 프로필에 반영되지 않았습니다.")
    }
    try await expectOrganizationIssue { _ = try await owner.api.createOrganization(name: group.name) }
    let unknown = try await expectOrganizationIssue {
        _ = try await owner.api.addOrganizationMember("unknown@example.invalid", to: group.id)
    }
    try await expectOrganizationIssue { try await owner.api.leaveOrganization(group.id) }
    let opened = try await owner.create(name: "연구 노트", organizationID: group.id)
    try await expectOrganizationIssue { try await owner.api.deleteOrganization(group.id) }
    let sync = WorktreeProfile.current?.isSync == true
    if sync {
        try await checkOrganizationGuest(opened, owner: owner, other: other, group: group)
    }
    try await expectOrganizationIssue { _ = try await api.organizationMembers(group.id) }

    let roster = try await owner.api.addOrganizationMember("  \(member.email.uppercased()) ", to: group.id)
    try await other.refresh()
    guard roster.count == 2, roster.contains(member), roster.contains(admin),
          try await api.organizationMembers(group.id) == roster,
          other.profile.organizations.contains(where: { $0.id == group.id && $0.role == "member" }) else {
        throw WorkspaceIssue("조직 멤버 명단과 현재 소속이 일치하지 않습니다.")
    }
    try await expectOrganizationIssue { _ = try await owner.api.addOrganizationMember(member.email, to: group.id) }
    try await checkMemberPermissions(other, in: group.id, admin: admin.userID)
    if sync {
        try await checkOrganizationEditor(opened, owner: owner, other: other)
        try await checkRevocationDuringRefresh(other, workspace: opened.binding.workspace)
        try await checkRejoinDuringProfileSave(other, owner: owner.api, groupID: group.id,
                                              workspace: opened.binding.workspace)
    } else {
        guard other.choices.isEmpty else { throw WorkspaceIssue("미게시 공간이 다른 멤버에게 노출되었습니다.") }
    }

    let stale = other.profile
    var unavailableKeychain = api
    unavailableKeychain.onProfile = { _, _ in throw AccountError.invalid }
    let interrupted = try WorkspaceLibrary(api: unavailableKeychain, profile: stale, offline: false)
    var closed: Set<String>?
    interrupted.onMembershipLoss = { closed = $0 }
    let remaining = try await owner.api.removeOrganizationMember(member.userID, from: group.id)
    do {
        try await interrupted.refresh()
        throw SyncFailure.invalid
    } catch AccountError.invalid {}
    let offline = try WorkspaceLibrary(api: api, profile: stale, offline: true)
    guard closed == (sync ? [opened.binding.workspace] : []),
          interrupted.profile == profile, interrupted.choices.isEmpty, offline.copies.isEmpty else {
        throw WorkspaceIssue("프로필 저장 실패 후 열린 공간이나 오프라인 사본의 권한이 남았습니다.")
    }
    try await other.refresh()
    guard remaining == [admin], other.profile == profile, other.choices.isEmpty else {
        throw WorkspaceIssue("멤버 제거 후 이전 공유 권한이 남았습니다.")
    }
    do {
        _ = try await api.workspace(opened.binding.workspace)
        throw SyncFailure.invalid
    } catch AccountError.notFound {}

    if sync { try await checkOrganizationPresence(opened, owner: owner, other: other) }
    _ = try await owner.api.addOrganizationMember(member.email, to: group.id)
    try await api.leaveOrganization(group.id)
    guard try await owner.api.organizationMembers(group.id) == [admin], try await api.me() == profile else {
        throw WorkspaceIssue("조직을 나간 뒤에도 멤버십이 남았습니다.")
    }
    try await owner.refresh()
    guard let space = owner.available.first(where: { $0.id == opened.binding.workspace }) else {
        throw SyncFailure.invalid
    }
    try await owner.moveToTrash(space)
    try await owner.api.deleteOrganization(group.id)
    let deleted = try await expectOrganizationIssue {
        _ = try await owner.api.addOrganizationMember(member.email, to: group.id)
    }
    guard unknown.localizedDescription.contains("계정"), deleted.localizedDescription.contains("조직") else {
        throw WorkspaceIssue("멤버 추가 실패 안내에 찾지 못한 계정이나 조직이 빠졌습니다.")
    }
    try await owner.refresh()
    guard !owner.profile.organizations.contains(group), owner.choices.allSatisfy({ $0.organizationID != group.id }),
          owner.trash.allSatisfy({ $0.organizationID != group.id }) else {
        throw WorkspaceIssue("삭제한 조직의 워크스페이스가 남았습니다.")
    }
    print("개인 조직 보호, 조직 생성·삭제와 멤버 추가·제거·탈퇴, 접근 권한 회수 통과")
}

@MainActor
private func checkMemberPermissions(_ member: WorkspaceLibrary, in group: String, admin: String) async throws {
    try await expectOrganizationIssue { _ = try await member.api.removeOrganizationMember(admin, from: group) }
    try await expectOrganizationIssue { try await member.api.deleteOrganization(group) }
    do {
        _ = try await member.create(name: "권한 없음", organizationID: group)
        throw SyncFailure.invalid
    } catch WorkspaceStoreError.invalidEntry {}
    guard member.copies.isEmpty else { throw WorkspaceIssue("거부한 등록 요청이 로컬 사본으로 남았습니다.") }
    do {
        _ = try await member.api.register(organizationID: group, name: "멤버의 공간", requestID: UUID().uuidString)
        throw SyncFailure.invalid
    } catch AccountError.notFound {}
}

@MainActor
private func checkOrganizationGuest(_ opened: OpenWorkspace, owner: WorkspaceLibrary,
                                    other: WorkspaceLibrary, group: AccountOrganization) async throws {
    let endpoint = try SyncEndpoint(api: owner.api, binding: opened.binding)
    try await WorkspaceSync(store: opened.store, endpoint: endpoint).synchronize()
    let scope = ShareScope(workspace: opened.binding.workspace, document: nil)
    _ = try await owner.api.share(scope, with: other.profile.email, as: .viewer)
    try await other.refresh()
    guard other.profile.organizations.contains(where: { $0.id == group.id && $0.role == "guest" }),
          other.choices.first?.sharedAccess?.role == .viewer,
          try await owner.api.organizationMembers(group.id).count == 1 else {
        throw WorkspaceIssue("직접 공유를 받은 사람이 조직 멤버에 포함됐습니다.")
    }
    try await checkRestoredGuestLink(opened, owner: owner, guest: other)
}

@MainActor
private func checkRestoredGuestLink(_ opened: OpenWorkspace, owner: WorkspaceLibrary,
                                    guest: WorkspaceLibrary) async throws {
    try await owner.refresh()
    guard let space = owner.available.first(where: { $0.id == opened.binding.workspace }),
          let document = try opened.store.entries().first(where: { $0.kind == .document }),
          let link = space.link(to: document.id) else { throw SyncFailure.invalid }
    try await owner.moveToTrash(space)
    guard let deleted = owner.trash.first(where: { $0.id == space.id }) else { throw SyncFailure.invalid }

    // The guest's only grant is hidden at /me, then restored before /workspaces.
    var api = guest.api
    var restored = false
    api.onProfile = { _, profile in
        guard !restored else { return }
        guard profile.organizationsByID[space.organizationID] == nil else { throw SyncFailure.invalid }
        try await owner.restore(deleted)
        restored = true
    }
    let library = try WorkspaceLibrary(api: api, profile: guest.profile, offline: false)
    let choice = try await library.resolve(link)
    guard restored, choice.id == space.id, choice.sharedAccess?.role == .viewer,
          library.profile.organizationsByID[space.organizationID]?.role == "guest" else {
        throw WorkspaceIssue("목록 갱신 중 복원한 공유 공간의 문서 링크가 열리지 않았습니다.")
    }
    print("프로필과 목록 조회 사이에 복원한 공유 공간의 문서 링크와 열람 권한 통과")
}

@MainActor
private func checkOrganizationEditor(_ opened: OpenWorkspace, owner: WorkspaceLibrary,
                                     other: WorkspaceLibrary) async throws {
    let scope = ShareScope(workspace: opened.binding.workspace, document: nil)
    let collaborators = try await owner.api.members(in: scope)
    guard let space = other.choices.first(where: { $0.id == opened.binding.workspace }), space.sharedAccess == nil,
          let remote = space.remote, remote.role == .editor, remote.canManage == false, remote.inherited == true,
          collaborators.contains(where: { $0.userID == other.api.userID && $0.role == .editor && $0.readOnly }) else {
        throw WorkspaceIssue("워크스페이스에 조직 멤버의 편집 권한이 반영되지 않았습니다.")
    }
    let copy = try await other.openChoice(space)
    let document = try copy.store.create(.document, name: "멤버가 추가한 문서", parent: nil)
    let sender = try SyncEndpoint(api: other.api, binding: copy.binding)
    try await WorkspaceSync(store: copy.store, endpoint: sender).synchronize()
    let receiver = try SyncEndpoint(api: owner.api, binding: opened.binding)
    try await WorkspaceSync(store: opened.store, endpoint: receiver).synchronize()
    guard try opened.store.entries().contains(where: { $0.id == document.id }) else {
        throw WorkspaceIssue("멤버의 편집이 관리자에게 반영되지 않았습니다.")
    }
}

@MainActor
private func checkRevocationDuringRefresh(_ member: WorkspaceLibrary, workspace: String) async throws {
    // Simulate a sync worker receiving 404 while the catalog request still returns a visible space.
    var api = member.api
    weak var pending: WorkspaceLibrary?
    api.onProfile = { _, _ in
        pending?.revoke(workspace)
        pending = nil
    }
    let library = try WorkspaceLibrary(api: api, profile: member.profile, offline: false)
    guard library.copies.contains(where: { $0.remoteID == workspace }) else { throw SyncFailure.invalid }
    pending = library
    try await library.refresh()
    let offline = try WorkspaceLibrary(api: member.api, profile: member.profile, offline: true)
    guard library.choices.isEmpty, offline.copies.isEmpty else {
        throw WorkspaceIssue("늦게 도착한 목록이 회수된 오프라인 사본을 다시 노출했습니다.")
    }

    // Only a new request after the revocation may confirm that access was granted again.
    try await library.refresh()
    guard library.choices.contains(where: { $0.id == workspace && $0.copy != nil }) else {
        throw WorkspaceIssue("새 요청으로 확인한 조직 멤버의 접근 권한이 복구되지 않았습니다.")
    }
}

@MainActor
private func checkRejoinDuringProfileSave(_ member: WorkspaceLibrary, owner: AccountAPI, groupID: String,
                                          workspace: String) async throws {
    guard let group = member.profile.organizationsByID[groupID], group.role == "member" else {
        throw SyncFailure.invalid
    }
    for leaving in [false, true] {
        var api = member.api
        weak var pending: WorkspaceLibrary?
        api.onProfile = { _, profile in
            guard let current = pending else { return }
            pending = nil
            guard profile.organizationsByID[groupID] == nil,
                  !current.copies.contains(where: { $0.remoteID == workspace }) else { throw SyncFailure.invalid }
            // Another window confirms the new membership before the earlier save returns.
            _ = try await owner.addOrganizationMember(profile.email, to: groupID)
            try await current.refreshForAccessCheck()
        }
        let library = try WorkspaceLibrary(api: api, profile: member.profile, offline: false)
        var closed = Set<String>()
        library.onMembershipLoss = { closed.formUnion($0) }
        pending = library
        if leaving {
            try await api.leaveOrganization(groupID)
            try await library.recordMembership(group, joined: false)
        } else {
            _ = try await owner.removeOrganizationMember(api.userID, from: groupID)
            try await library.refresh()
        }
        guard pending == nil, !closed.contains(workspace), library.profile.organizations.contains(group),
              library.choices.first(where: { $0.id == workspace })?.copy?.access?.inherited == true else {
            throw WorkspaceIssue("이전 멤버십 해제 알림이 재가입을 확인한 워크스페이스를 닫았습니다.")
        }
    }
    print("내보내기·탈퇴 프로필 저장 중 다른 창에서 재가입을 확인한 공간 유지 통과")
    try await checkReinvitedViewerCache(member, owner: owner, groupID: groupID, workspace: workspace)
}

@MainActor
private func checkReinvitedViewerCache(_ member: WorkspaceLibrary, owner: AccountAPI, groupID: String,
                                        workspace: String) async throws {
    guard let copy = member.copies.first(where: { $0.remoteID == workspace }) else { throw SyncFailure.invalid }
    var api = member.api
    weak var pending: WorkspaceLibrary?
    api.onProfile = { _, profile in
        guard let current = pending else { return }
        pending = nil
        let scope = ShareScope(workspace: workspace, document: nil)
        _ = try await owner.share(scope, with: profile.email, as: .viewer)
        // The new grant is valid online even if the old offline copy must stay hidden.
        let root = copy.url.deletingLastPathComponent().deletingLastPathComponent()
        let link = root.appending(component: "재초대 목록 저장 실패")
        try FileManager.default.linkItem(at: root.appending(component: "copies.json"), to: link)
        defer { try? FileManager.default.removeItem(at: link) }
        do {
            try await current.refreshForAccessCheck()
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
    }
    let library = try WorkspaceLibrary(api: api, profile: member.profile, offline: false)
    var closed = Set<String>()
    library.onMembershipLoss = { closed.formUnion($0) }
    pending = library
    _ = try await owner.removeOrganizationMember(api.userID, from: groupID)
    try await library.refresh()
    let offline = try WorkspaceLibrary(api: member.api, profile: member.profile, offline: true)
    guard pending == nil, !closed.contains(workspace),
          library.available.first(where: { $0.id == workspace })?.role == .viewer,
          !offline.copies.contains(where: { $0.remoteID == workspace }) else {
        throw WorkspaceIssue("목록 저장 실패 후 재초대된 열람 창 또는 오프라인 사본의 권한이 다릅니다.")
    }
    _ = try await owner.addOrganizationMember(member.profile.email, to: groupID)
    try await library.refresh()
    let restored = try WorkspaceLibrary(api: member.api, profile: library.profile, offline: true)
    guard restored.copies.first(where: { $0.remoteID == workspace })?.access?.inherited == true else {
        throw WorkspaceIssue("재가입 후 목록을 저장했지만 오프라인 사본을 다시 열 수 없습니다.")
    }
    print("재초대된 열람 창 유지와 목록 저장 실패 시 오프라인 권한 차단·복구 통과")
}

@MainActor
@discardableResult
private func expectOrganizationIssue(line: UInt = #line, _ action: () async throws -> Void) async throws -> WorkspaceIssue {
    do { try await action() }
    catch let issue as WorkspaceIssue { return issue }
    throw WorkspaceIssue("허용되지 않은 조직 요청이 성공했습니다. 검사 줄 \(line)")
}
