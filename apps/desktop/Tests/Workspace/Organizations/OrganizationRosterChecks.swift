import AppKit

@MainActor
func checkRosterPosition(_ panel: NavigationSidebar, group: AccountOrganization, library: WorkspaceLibrary) throws {
    let view = panel.organizations
    let table = view.roster
    let original = view.members
    guard view.selected == group, let admin = original.first(where: { $0.userID == library.api.userID }) else {
        throw SyncFailure.invalid
    }
    func show(_ members: [OrganizationMember]) {
        view.show(members, in: group.id, library: library)
        view.layoutSubtreeIfNeeded()
    }
    defer { show(original) }
    var people = [admin] + (1..<128).map {
        OrganizationMember(userID: UUID().uuidString, email: "member\($0)@example.invalid", role: "member")
    }
    show(people)
    table.scrollRowToVisible(127)
    view.configure(reload: true)
    view.layoutSubtreeIfNeeded()
    guard view.members.isEmpty, !view.canChange, !view.add.isEnabled, table.numberOfRows == 0 else {
        throw WorkspaceIssue("권한을 확인하는 동안 이전 명단이 남았습니다.")
    }
    view.configure(reload: true)
    show(people)
    guard table.visibleRect.contains(table.rect(ofRow: 127)) else {
        throw WorkspaceIssue("명단을 다시 읽은 후 마지막 멤버가 보이지 않습니다.")
    }
    people.removeLast()
    show(people)
    guard table.visibleRect.contains(table.rect(ofRow: 126)) else { throw SyncFailure.invalid }

    // A partially visible row follows its member. Removing that member leaves its successor in place.
    let top = table.rect(ofRow: 64).minY + 10
    table.scroll(NSPoint(x: 0, y: top))
    let person = people[64]
    people.remove(at: 1)
    show(people)
    guard view.members[63] == person, table.visibleRect.minY == top - table.rowHeight else {
        throw WorkspaceIssue("앞쪽 멤버가 빠지자 보던 위치가 달라졌습니다.")
    }
    people.remove(at: 63)
    show(people)
    guard table.visibleRect.minY == top - table.rowHeight else { throw SyncFailure.invalid }
    table.scrollRowToVisible(0)
    show(people)
    guard table.visibleRect.minY == 0 else { throw SyncFailure.invalid }

    table.scrollRowToVisible(100)
    view.configure(reload: true)
    let pending = view.reading
    panel.organizationID = library.profile.personalOrganizationID
    view.configure()
    show(people)
    guard pending?.isCancelled == true, view.personal, view.members.isEmpty else { throw SyncFailure.invalid }
    panel.organizationID = group.id
    view.configure()
    show(people)
    guard view.selected == group, table.visibleRect.minY == 0 else {
        throw WorkspaceIssue("조직을 바꾼 뒤 이전 명단의 스크롤 위치가 남았습니다.")
    }
    print("멤버 명단 갱신과 내보내기 후 위치 유지, 조직 전환 시 초기화 통과")
}

// A second device can change membership while a confirmation sheet is open.
@MainActor
func checkRosterConflict(_ app: WorkspaceApplication, first: WorkspaceWindow, second: WorkspaceWindow,
                         peer: AccountAPI) async throws {
    guard let library = app.current, let previous = first.panel.organizations.selected else {
        throw SyncFailure.invalid
    }
    let api = library.api
    let group = try await api.createOrganization(name: "동시 멤버 변경")
    let email = try await peer.me().email
    let roster = try await api.addOrganizationMember(email, to: group.id)
    guard let person = roster.first(where: { $0.userID == peer.userID }) else { throw SyncFailure.invalid }
    try await library.refresh()
    for window in [first, second] {
        if window.visiblePanel != .organizations { window.selectPanel(.organizations) }
        window.panel.onExplorerAction?(.organization(group.id))
        await window.panel.organizations.reading?.value
        guard window.panel.organizations.members == roster else { throw SyncFailure.invalid }
    }

    func conflict(_ change: OrganizationChange, from owner: WorkspaceWindow) async throws {
        do {
            try await app.manageOrganization(change, from: owner, library: library)
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
        await app.catalogRefresh?.value
        let current = try await api.organizationMembers(group.id)
        for window in [first, second] {
            let view = window.panel.organizations
            await view.reading?.value
            guard view.selected == group, view.members == current, view.canChange else {
                throw WorkspaceIssue("멤버 변경 충돌 후 다른 창에 이전 명단이 남았습니다.")
            }
        }
    }

    try await peer.leaveOrganization(group.id)
    try await conflict(.remove(person, from: group), from: first)
    _ = try await api.addOrganizationMember(email, to: group.id)
    try await conflict(.add(email, to: group), from: second)
    try await api.deleteOrganization(group.id)
    try await library.refresh()
    first.panel.onExplorerAction?(.organization(previous.id))
    await first.panel.organizations.reading?.value
    guard first.panel.organizations.selected == previous else { throw SyncFailure.invalid }
    print("다른 기기에서 이미 탈퇴·추가한 멤버를 두 창에 동시에 반영 통과")
}
