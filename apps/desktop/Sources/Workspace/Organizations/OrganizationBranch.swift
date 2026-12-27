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
    private(set) var agents: [OrganizationAgent] = []

    var childCount: Int {
        people.isEmpty ? 1 : people.count + agents.count + (notice.failed ? 1 : 0)
    }

    func child(_ index: Int) -> NSObject {
        if people.indices.contains(index) { return people[index] }
        let offset = index - people.count
        if agents.indices.contains(offset) { return agents[offset] }
        return notice
    }

    init(_ group: AccountOrganization, personal: Bool) {
        self.group = group
        self.personal = personal
    }

    func reset(message: String = "멤버를 불러오는 중…", failed: Bool = false) {
        reading?.cancel()
        reading = nil
        people.removeAll()
        agents.removeAll()
        notice.text = message
        notice.failed = failed
    }

    func showOwner(_ profile: AccountProfile) {
        assert(personal && group.id == profile.personalOrganizationID && group.role == "admin")
        reset()
        let email = profile.email.isEmpty ? "사용자 \(profile.userID.prefix(8))" : profile.email
        let owner = OrganizationMember(userID: profile.userID, email: email, role: group.role)
        people = [OrganizationPerson(owner)]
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
                // The human roster remains available even when the server cannot list agents.
                let agents: Result<[OrganizationAgent], Error>
                do { agents = .success(try await library.api.organizationAgents(group)) }
                catch { agents = .failure(error) }
                try Task.checkCancellation()
                sidebar?.show(members, in: group.id, library: library, agents: agents)
            } catch {
                guard !Task.isCancelled, let self, let sidebar, sidebar.branch(for: group) === self else { return }
                sidebar.showError(error.localizedDescription, in: self)
            }
        }
    }

    func replace(_ members: [OrganizationMember], agents result: Result<[OrganizationAgent], Error>?) {
        assert(!personal && !members.isEmpty)
        reading?.cancel()
        reading = nil
        people = members.map(OrganizationPerson.init)
        guard let result else { return }
        switch result {
        case .success(let list):
            agents = list
            notice.failed = false
        case .failure(let error):
            agents = []
            notice.failed = true
            notice.text = "에이전트 목록 · " + error.localizedDescription
        }
    }
}
