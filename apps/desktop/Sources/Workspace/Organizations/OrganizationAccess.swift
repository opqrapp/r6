extension AccountProfile {
    var organizationsByID: [String: AccountOrganization] {
        Dictionary(uniqueKeysWithValues: organizations.map { ($0.id, $0) })
    }

    func managedOrganization(_ id: String?) -> AccountOrganization? {
        organizations.first { $0.id == id && $0.role == "admin" }
    }

    // Different administrators may choose the same name. Keep actions bound to the full ID.
    func organizationTitle(_ group: AccountOrganization) -> String {
        guard organizations.contains(where: { $0.id != group.id && $0.name == group.name }) else {
            return group.name
        }
        if group.id == personalOrganizationID { return group.name + " (나)" }
        return "\(group.name) · \(group.id.prefix(6))"
    }
}

extension AccountOrganization {
    // A later document invitation must not reopen an old organization-wide copy offline.
    func allowsWorkspace(_ access: CollaborationAccess?) -> Bool {
        switch role {
        case "admin": access == nil || access?.role == .owner
        case "member": access?.inherited == true && access?.role == .editor && access?.documentID == nil
        case "guest": access?.isDirectShare == true
        default: false
        }
    }
}
