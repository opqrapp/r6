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
}
#endif
