import AppKit

@MainActor
func checkRosterPosition(_ panel: NavigationSidebar, group: AccountOrganization, library: WorkspaceLibrary) throws {
    let view = panel.organizations
    let tree = view.tree
    let original = view.members(in: group)
    guard let branch = view.branch(for: group), let admin = original.first(where: { $0.userID == library.api.userID })
    else { throw SyncFailure.invalid }
    func show(_ members: [OrganizationMember]) {
        view.show(members, in: group.id, library: library)
        view.layoutSubtreeIfNeeded()
    }
    defer { show(original) }
    var people = [admin] + (1..<128).map {
        OrganizationMember(userID: UUID().uuidString, email: "member\($0)@example.invalid", role: "member")
    }
    show(people)
    let start = tree.row(forItem: branch) + 1
    guard start > 0, tree.numberOfRows >= start + people.count else { throw SyncFailure.invalid }
    tree.scrollRowToVisible(start + 127)
    view.configure(reload: true)
    view.layoutSubtreeIfNeeded()
    guard view.members(in: group).isEmpty, !view.canChange(group), view.menu(for: group) == nil,
          tree.numberOfChildren(ofItem: branch) == 1, tree.row(forItem: branch.notice) == start,
          view.composing == nil else {
        throw WorkspaceIssue("권한을 확인하는 동안 이전 명단이 남았습니다.")
    }
    view.configure(reload: true)
    show(people)
    guard tree.visibleRect.maxY >= tree.rect(ofRow: start + 127).maxY else {
        throw WorkspaceIssue("명단을 다시 읽은 후 마지막 멤버가 보이지 않습니다.")
    }
    people.removeLast()
    show(people)
    guard tree.visibleRect.maxY >= tree.rect(ofRow: start + 126).maxY else { throw SyncFailure.invalid }

    // A partially visible row follows its member. Removing that member leaves its successor in place.
    let top = tree.rect(ofRow: start + 64).minY + 10
    tree.scroll(NSPoint(x: 0, y: top))
    let person = people[64]
    people.remove(at: 1)
    show(people)
    let expected = tree.rect(ofRow: start + 63).minY + 10
    // Mixed row heights produce fractional estimates. NSClipView snaps to a display pixel.
    let pixel = 1 / (tree.window?.backingScaleFactor ?? 1)
    guard view.members(in: group)[63] == person, tree.rows(in: tree.visibleRect).location == start + 63,
          abs(tree.visibleRect.minY - expected) <= pixel else {
        throw WorkspaceIssue("앞쪽 멤버가 빠지자 보던 위치가 달라졌습니다.")
    }
    people.remove(at: 63)
    show(people)
    guard tree.rows(in: tree.visibleRect).location == start + 63,
          abs(tree.visibleRect.minY - expected) <= pixel else { throw SyncFailure.invalid }
    tree.scrollRowToVisible(0)
    show(people)
    guard abs(tree.visibleRect.minY) <= pixel else {
        throw WorkspaceIssue("명단 맨 위로 이동한 뒤 위치가 바뀌었습니다. \(tree.visibleRect)")
    }
    print("트리에서 명단 갱신과 내보내기 후 보던 멤버 위치 유지 통과")
}

@MainActor
func checkDuplicateAddresses(_ view: OrganizationSidebar, window: NSWindow, group: AccountOrganization,
                             library: WorkspaceLibrary) async throws {
    let original = view.members(in: group)
    defer { view.show(original, in: group.id, library: library) }
    let pair = ["ABCDEF01", "ABCDEF11"].map {
        OrganizationMember(userID: $0 + "-0000-4000-8000-000000000000", email: "same@example.invalid", role: "member")
    }
    view.show(original + pair, in: group.id, library: library)
    guard let branch = view.branch(for: group) else { throw SyncFailure.invalid }
    for person in pair {
        let label = "\(person.email) · \(person.userID.prefix(7))"
        guard let index = view.members(in: group).firstIndex(of: person) else { throw SyncFailure.invalid }
        let row = view.tree.row(forItem: branch) + 1 + index
        guard let cell = view.tree.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView,
              cell.textField?.stringValue == label, cell.toolTip?.contains(label) == true,
              let more = cell.subviews.compactMap({ $0 as? NSButton }).first,
              more.accessibilityLabel()?.contains(label) == true else { throw SyncFailure.invalid }
        try performOrganizationAction(view.menu(for: group, member: person), "내보내기…")
        try await answerOrganizationSheet(window, "취소", account: label)
    }
}

// A second device can change membership while a confirmation sheet is open.
@MainActor
func checkRosterConflict(_ app: WorkspaceApplication, first: WorkspaceWindow, second: WorkspaceWindow,
                         peer: AccountAPI) async throws {
    guard let library = app.current else { throw SyncFailure.invalid }
    let api = library.api
    let group = try await api.createOrganization(name: "동시 멤버 변경")
    let email = try await peer.me().email
    let roster = try await inviteAndJoin(api, peer, group: group.id)
    guard let person = roster.first(where: { $0.userID == peer.userID }) else { throw SyncFailure.invalid }
    try await library.refresh()
    app.updateExplorers(library)
    for window in [first, second] {
        if window.visiblePanel != .organizations { window.selectPanel(.organizations) }
        let view = window.panel.organizations
        await view.branch(for: group)?.reading?.value
        guard view.members(in: group) == roster else { throw SyncFailure.invalid }
    }
    let a = first.panel.organizations
    let b = second.panel.organizations
    guard let here = a.branch(for: group), let there = b.branch(for: group) else { throw SyncFailure.invalid }
    a.tree.collapseItem(here)
    guard b.tree.isItemExpanded(there), b.members(in: group) == roster else {
        throw WorkspaceIssue("한 창에서 조직을 접자 다른 창의 명단이 바뀌었습니다.")
    }
    a.tree.expandItem(here)
    await here.reading?.value

    func conflict(_ change: OrganizationChange, from owner: WorkspaceWindow) async throws {
        do {
            try await app.manageOrganization(change, from: owner, library: library)
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
        await app.catalogRefresh?.value
        let current = try await api.organizationMembers(group.id)
        for window in [first, second] {
            let view = window.panel.organizations
            await view.branch(for: group)?.reading?.value
            guard view.members(in: group) == current, view.canChange(group) else {
                throw WorkspaceIssue("멤버 변경 충돌 후 다른 창에 이전 명단이 남았습니다.")
            }
        }
    }

    try await peer.leaveOrganization(group.id)
    try await conflict(.remove(person, from: group), from: first)
    _ = try await inviteAndJoin(api, peer, group: group.id)
    try await conflict(.invite(email, to: group), from: second)
    try await api.deleteOrganization(group.id)
    try await library.refresh()
    app.updateExplorers(library)
    guard a.branch(for: group) == nil, b.branch(for: group) == nil else { throw SyncFailure.invalid }
    print("다른 기기에서 이미 탈퇴·추가한 멤버를 두 창에 동시에 반영 통과")
}
