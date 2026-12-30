#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func checkWorkspaceAdmin(_ store: WorkspaceStore) throws {
        let group = AccountOrganization(id: UUID().uuidString, name: "조직", role: "admin")
        var account = AccountProfile(userID: UUID().uuidString, email: "owner@example.org",
                                     personalOrganizationID: group.id, organizations: [group])
        var item = AccountWorkspace(id: UUID().uuidString, organizationID: group.id, name: "회의",
                                    published: true, canMigrateLocalV2: false, revision: 4,
                                    deleted: false, isDefault: false, canManage: true)
        func validate(_ command: UInt64, _ name: String, expected: Bool,
                      changed: Bool = false, primary: Bool = false) throws {
            let target = WorkspaceAdministration.Target(command: command, document: 12, group: group,
                                                        workspace: command == 540 ? nil : item)
            var current = item
            if changed { current.revision = 5 }
            let choice = WorkspaceChoice(id: item.id, name: item.name, organizationID: group.id, remote: current,
                                         copy: nil, isDefault: primary)
            let valid = (try? target.validate(profile: account, choices: item.deleted == true ? [] : [choice],
                                              trash: item.deleted == true ? [current] : [], name: name, document: 12)) != nil
            try check(valid == expected)
        }
        try checkCompanyWorkspace(store)
        try checkCreationMenu(account)
        try validate(540, "새 작업", expected: true)
        try validate(540, "회의", expected: false)
        try validate(541, "../이름", expected: false)
        try validate(541, "변경", expected: true)
        try validate(542, "휴지통", expected: true)
        try validate(542, "휴지통", expected: false, changed: true)
        try validate(542, "휴지통", expected: false, primary: true)
        try validate(542, "삭제", expected: false)
        item.canManage = false
        try validate(541, "이름", expected: false)
        item.canManage = true
        item.deleted = true
        try validate(543, "복원", expected: true)
        try validate(543, "복원", expected: false, changed: true)
        try validate(540, "회의", expected: false)
        account = AccountProfile(userID: account.userID, email: account.email, personalOrganizationID: "",
                                 organizations: [.init(id: group.id, name: "조직", role: "member")])
        try validate(540, "새 작업", expected: false)
        try validate(543, "복원", expected: false)
        try WorkspaceAdministration.checkUploaded(store)
        try checkRecoveryCopies(store)
    }

    private func checkCompanyWorkspace(_ fixture: WorkspaceStore) throws {
        let url = fixture.url.deletingLastPathComponent().appending(component: "회사 작업공간.r6workspace")
        let company = try WorkspaceStore(url: url, create: true)
        try company.createWorkNote()
        let entries = try company.explorerEntries()
        guard entries.count == 2,
              let folder = entries.first(where: { $0.kind == .folder && $0.name == "업무" }),
              let note = entries.first(where: { $0.kind == .document && $0.name == "첫 업무 노트" }) else {
            throw WorkspaceStoreError.corrupt
        }
        try check(folder.parent == nil && note.parent == folder.id && !note.isPrivateEntry)
        let rows = try company.load(note.id).rows
        try check(rows.count == 1 && rows.first?.content.first?.text == "")
    }

    private func checkCreationMenu(_ owner: AccountProfile) throws {
        let team = AccountOrganization(id: UUID().uuidString, name: "팀", role: "admin")
        let member = AccountOrganization(id: UUID().uuidString, name: "팀", role: "member")
        let guest = AccountOrganization(id: UUID().uuidString, name: "공유 문서", role: "guest")
        let profile = AccountProfile(userID: owner.userID, email: owner.email,
                                     personalOrganizationID: owner.personalOrganizationID,
                                     organizations: owner.organizations + [team, member, guest])
        let admin = WorkspaceAdministration()
        func choices(_ account: AccountProfile, _ doc: UInt64 = 12) throws -> [DesktopRow] {
            try admin.creationChoices(profile: account, document: doc, issue: service.issueID)
        }
        let rows = try choices(profile)
        try check(rows.count == 2 && rows[0].b == 1 && rows[1].b == 2)
        try check(rows[1].title == profile.organizationTitle(team) && rows[1].a != rows[0].a)
        let token = rows[1].a
        try check(admin.actions[token]?.group == team && admin.actions[token]?.command == 540)
        try check(choices(profile)[1].a == token)
        try check(choices(owner).count == 1 && admin.actions[token] == nil)
        let next = try choices(profile)[1].a
        try check(next != token && choices(profile, 13)[1].a != next)
        try check(admin.actions[next] == nil)
    }
}
#endif
