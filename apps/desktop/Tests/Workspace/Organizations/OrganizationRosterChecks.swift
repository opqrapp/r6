import AppKit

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
