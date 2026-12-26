extension AccountProfile {
    var organizationsByID: [String: AccountOrganization] {
        Dictionary(uniqueKeysWithValues: organizations.map { ($0.id, $0) })
    }

    func managedOrganization(_ id: String?) -> AccountOrganization? {
        organizations.first { $0.id == id && $0.role == "admin" }
    }

    // Different administrators may choose the same name. Keep actions bound to the full ID.
    func organizationTitle(_ group: AccountOrganization) -> String {
        let matches = organizations.filter { $0.id != group.id && $0.name == group.name }
        guard !matches.isEmpty else { return group.name }
        let personal = group.id == personalOrganizationID
        let suffix = personal ? "나" : shortID(group.id, among: matches.map(\.id))
        let title = personal ? group.name + " (나)" : "\(group.name) · \(suffix)"
        // Names cannot contain "/". Keep the distinction visible even when the middle is elided.
        if organizations.contains(where: { $0.name == title }) { return "\(suffix) / \(group.name)" }
        return title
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
