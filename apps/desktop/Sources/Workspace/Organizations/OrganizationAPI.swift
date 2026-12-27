import Foundation

struct OrganizationMember: Decodable, Equatable, Sendable {
    let userID: String
    let email: String
    let role: String
}

extension AccountAPI {
    static func organizationName(_ name: String) throws -> String {
        // NSString's precomposition can truncate a long run of expanding combining marks.
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let title = trimmed.applyingTransform(StringTransform("NFC"), reverse: false),
              WorkspaceLibrary.isValidName(title) else {
            throw WorkspaceIssue("조직 이름은 180바이트 이내로 입력하세요. 점으로 시작하거나 /, \\, : 기호를 쓸 수 없습니다.")
        }
        return title
    }

    func createOrganization(name: String) async throws -> AccountOrganization {
        let title = try Self.organizationName(name)
        do {
            let data = try await organizationRequest("POST", path: "organizations", body: ["name": title])
            let organization = try AccountHTTP.decode(AccountOrganization.self, from: data)
            guard UUID(uuidString: organization.id)?.uuidString == organization.id,
                  organization.name == title, organization.role == "admin" else { throw AccountError.invalid }
            return organization
        } catch AccountError.rejected(409) {
            throw WorkspaceIssue("이미 같은 이름의 조직을 관리하고 있습니다. 조직 목록을 새로고침해 확인하세요.")
        }
    }

    func deleteOrganization(_ organizationID: String) async throws {
        do {
            _ = try await organizationRequest("DELETE", path: organizationPath(organizationID))
        } catch AccountError.rejected(409) {
            throw WorkspaceIssue("조직에 남은 항목이 있습니다. 항목을 만든 기기에서 등록과 동기화를 마친 뒤 탐색기에서 모두 휴지통으로 옮겨 주세요.")
        }
    }

    func organizationMembers(_ organizationID: String) async throws -> [OrganizationMember] {
        let path = try organizationPath(organizationID) + "/members"
        return try await checkedOrganizationMembers(organizationRequest("GET", path: path))
    }

    func removeOrganizationMember(_ userID: String, from organizationID: String) async throws -> [OrganizationMember] {
        guard userID != self.userID else { throw AccountError.invalid }
        let path = try organizationPath(organizationID, member: userID)
        let members = try await checkedOrganizationMembers(organizationRequest("DELETE", path: path))
        guard !members.contains(where: { $0.userID == userID }) else { throw AccountError.invalid }
        return members
    }

    func leaveOrganization(_ organizationID: String) async throws {
        _ = try await organizationRequest("DELETE", path: organizationPath(organizationID, member: userID))
    }

    func organizationPath(_ id: String, member: String? = nil) throws -> String {
        guard UUID(uuidString: id)?.uuidString == id else { throw AccountError.invalid }
        let path = "organizations/" + id
        guard let member else { return path }
        guard UUID(uuidString: member)?.uuidString == member else { throw AccountError.invalid }
        return path + "/members/" + member
    }

    private func organizationRequest(_ method: String, path: String, body: [String: String]? = nil) async throws -> Data {
        do {
            let data = try body.map { try JSONEncoder().encode($0) }
            return try await send(method, path: path, body: data)
        } catch AccountError.notFound where method == "POST" {
            throw WorkspaceIssue("현재 서버에서는 조직을 만들 수 없습니다.")
        } catch AccountError.notFound {
            throw WorkspaceIssue("조직이나 멤버를 찾을 수 없거나 접근 권한이 없습니다.")
        } catch AccountError.rejected(403) {
            throw WorkspaceIssue("이 조직에서 해당 작업을 할 권한이 없습니다.")
        } catch AccountError.rejected(409) where method == "GET" || path.contains("/members/") {
            throw WorkspaceIssue("멤버 정보가 바뀌었습니다. 조직 목록을 새로 고쳐 주세요.")
        } catch AccountError.workspaceLimit {
            throw WorkspaceIssue("계정당 조직 수 또는 조직당 멤버 수 한도에 도달했습니다.")
        }
    }

    private func checkedOrganizationMembers(_ data: Data) throws -> [OrganizationMember] {
        struct Roster: Decodable {
            let members: [OrganizationMember]
        }
        let members = try AccountHTTP.decode(Roster.self, from: data).members
        guard members.count <= 128, Set(members.map(\.userID)).count == members.count,
              members.contains(where: { $0.userID == userID }),
              members.contains(where: { $0.role == "admin" }),
              members.allSatisfy({
                  ($0.role == "admin" || $0.role == "member") && Self.validMember(userID: $0.userID, email: $0.email)
              }) else { throw AccountError.invalid }
        return members
    }
}
