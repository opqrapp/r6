import AppKit

/// A user can occur in several organizations. Each occurrence needs its own outline item.
final class OrganizationPerson: NSObject {
    let member: OrganizationMember

    init(_ member: OrganizationMember) {
        self.member = member
    }
}

@MainActor
final class OrganizationBranch: NSObject {
    let group: AccountOrganization
    let personal: Bool
    let notice = SidebarNotice()
    private(set) var reading: Task<Void, Never>?
    private(set) var people: [OrganizationPerson] = []

    init(_ group: AccountOrganization, personal: Bool) {
        self.group = group
        self.personal = personal
    }

    func reset(message: String = "멤버를 불러오는 중…", failed: Bool = false) {
        reading?.cancel()
        reading = nil
        people.removeAll()
        notice.text = message
        notice.failed = failed
    }

    func read(_ library: WorkspaceLibrary, after previous: Task<Void, Never>?, in sidebar: OrganizationSidebar) {
        assert(!personal && !library.offline)
        reset()
        let group = self.group
        reading = Task { [weak self, weak sidebar] in
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                let members = try await library.api.organizationMembers(group.id)
                try Task.checkCancellation()
                sidebar?.show(members, in: group.id, library: library)
            } catch {
                guard !Task.isCancelled, let self, let sidebar, sidebar.branch(for: group) === self else { return }
                sidebar.showError(error.localizedDescription, in: self)
            }
        }
    }

    func replace(_ members: [OrganizationMember]) {
        assert(!personal && !members.isEmpty)
        reading?.cancel()
        reading = nil
        people = members.map(OrganizationPerson.init)
    }
}
