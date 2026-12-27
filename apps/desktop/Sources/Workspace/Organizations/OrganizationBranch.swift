import AppKit

/// A user can occur in several organizations. Each occurrence needs its own outline item.
final class OrganizationPerson: NSObject {
    let member: OrganizationMember

    init(_ member: OrganizationMember) {
        self.member = member
    }
}

final class PendingInvitation: NSObject {
    let invitation: OrganizationInvitation

    init(_ invitation: OrganizationInvitation) {
        self.invitation = invitation
    }
}

@MainActor
final class OrganizationBranch: NSObject {
    let group: AccountOrganization
    let personal: Bool
    let notice = SidebarNotice()
    private(set) var reading: Task<Void, Never>?
    private(set) var pending: [PendingInvitation] = []
    private(set) var people: [OrganizationPerson] = []
    private(set) var agents: [OrganizationAgent] = []

    var childCount: Int {
        people.isEmpty ? 1 : pending.count + people.count + agents.count + (notice.failed ? 1 : 0)
    }

    func child(_ index: Int) -> NSObject {
        if pending.indices.contains(index) { return pending[index] }
        let person = index - pending.count
        if people.indices.contains(person) { return people[person] }
        let offset = person - people.count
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
        pending.removeAll()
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

    func read(_ library: WorkspaceLibrary, after previous: Task<Void, Never>?, in sidebar: OrganizationSidebar,
              background: Bool = false) {
        assert(!personal && !library.offline && (!background || reading == nil))
        if !background { reset() }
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
                let invitations: Result<[OrganizationInvitation], Error>
                do {
                    let list = group.role == "admin" ? try await library.api.organizationInvitations(group.id) : []
                    invitations = .success(list)
                } catch { invitations = .failure(error) }
                try Task.checkCancellation()
                sidebar?.show(members, in: group.id, library: library, agents: agents, invitations: invitations)
            } catch {
                guard !Task.isCancelled, let self, let sidebar, sidebar.branch(for: group) === self else { return }
                sidebar.showError(error.localizedDescription, in: self)
            }
        }
    }

    func replace(_ members: [OrganizationMember], agents result: Result<[OrganizationAgent], Error>?,
                 invitations: Result<[OrganizationInvitation], Error>?) {
        assert(!personal && !members.isEmpty)
        reading?.cancel()
        reading = nil
        people = members.map(OrganizationPerson.init)
        if let result {
            do {
                agents = try result.get()
                notice.failed = false
            } catch {
                agents = []
                notice.failed = true
                notice.text = "에이전트 목록 · " + error.localizedDescription
            }
        }
        if let invitations {
            do { pending = try invitations.get().map(PendingInvitation.init) }
            catch {
                pending = []
                notice.failed = true
                notice.text = "보낸 초대 · " + error.localizedDescription
            }
        }
    }
}
