import Foundation

extension AccountOrganization {
    static func isValidName(_ name: String) -> Bool {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...255).contains(value.utf8.count) && value != "." && value != ".." &&
            !value.contains("/") && !value.contains("\\") && value.unicodeScalars.allSatisfy {
                let category = $0.properties.generalCategory
                return category != .control && category != .format
            }
    }
}

struct OrganizationInvite: Decodable, Sendable {
    let code: String
    let expiresAt: Date

    static func isValidCode(_ code: String) -> Bool {
        guard code.utf8.count == 43, !code.contains("+"), !code.contains("/") else { return false }
        let value = code.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="
        guard let bytes = Data(base64Encoded: value), bytes.count == 32 else { return false }
        return bytes.base64EncodedString() == value
    }
}

struct OrganizationPreview: Decodable, Sendable {
    let id: String
    let name: String
    let inviterEmail: String
}

extension AccountAPI {
    private struct Team: Decodable {
        let id: String
        let name: String

        func organization(creator: Bool) throws -> AccountOrganization {
            guard UUID(uuidString: id)?.uuidString == id, AccountOrganization.isValidName(name) else {
                throw AccountError.invalid
            }
            // Current teams give every member the administrator role. Refresh /me before opening.
            return AccountOrganization(id: id, name: name, role: "admin", canManageMembers: creator)
        }
    }

    func createOrganization(name: String, requestID: String = UUID().uuidString) async throws -> AccountOrganization {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AccountOrganization.isValidName(title), UUID(uuidString: requestID)?.uuidString == requestID else {
            throw WorkspaceIssue("공동 조직 이름을 확인하세요.")
        }
        let team: Team = try await teamRequest("teams", fields: ["name": title, "requestID": requestID])
        guard team.name == title else { throw AccountError.invalid }
        return try team.organization(creator: true)
    }

    func invite(organizationID: String) async throws -> OrganizationInvite {
        guard UUID(uuidString: organizationID)?.uuidString == organizationID else { throw AccountError.invalid }
        let result: OrganizationInvite = try await teamRequest("teams/" + organizationID + "/invites", fields: [:])
        guard OrganizationInvite.isValidCode(result.code), result.expiresAt > Date() else { throw AccountError.invalid }
        return result
    }

    func previewOrganization(code: String) async throws -> OrganizationPreview {
        let preview: OrganizationPreview = try await teamRequest("teams/preview", fields: ["code": code])
        guard UUID(uuidString: preview.id)?.uuidString == preview.id, AccountOrganization.isValidName(preview.name),
              preview.inviterEmail.utf8.count <= 512,
              preview.inviterEmail.rangeOfCharacter(from: .controlCharacters) == nil else { throw AccountError.invalid }
        return preview
    }

    func joinOrganization(code: String) async throws -> AccountOrganization {
        let team: Team = try await teamRequest("teams/join", fields: ["code": code])
        return try team.organization(creator: false)
    }

    func organizationMembers(organizationID: String) async throws -> [CommentMember] {
        let data = try await memberRequest(organizationID: organizationID, remove: nil)
        let directory = try AccountHTTP.decode(MemberDirectory.self, from: data)
        return try directory.validated(for: userID)
    }

    func removeMember(userID: String, organizationID: String) async throws {
        guard self.userID != userID else { throw WorkspaceIssue("자기 자신을 제외할 수 없습니다.") }
        let data = try await memberRequest(organizationID: organizationID, remove: userID)
        guard data.isEmpty else { throw AccountError.invalid }
    }

    private func memberRequest(organizationID: String, remove: String?) async throws -> Data {
        guard UUID(uuidString: organizationID)?.uuidString == organizationID else { throw AccountError.invalid }
        let path = "teams/" + organizationID + "/members"
        do {
            guard let remove else { return try await send("GET", path: path) }
            guard UUID(uuidString: remove)?.uuidString == remove else { throw AccountError.invalid }
            return try await send("DELETE", path: path + "/" + remove)
        } catch AccountError.notFound {
            throw WorkspaceIssue("이 공동 조직의 멤버를 관리할 권한이 없습니다.")
        } catch AccountError.rejected(409) {
            throw WorkspaceIssue("공동 조직을 만든 사람은 제외할 수 없습니다.")
        }
    }

    private func teamRequest<T: Decodable>(_ path: String, fields: [String: String]) async throws -> T {
        if let code = fields["code"], !OrganizationInvite.isValidCode(code) {
            throw WorkspaceIssue("초대 코드가 올바르지 않습니다. 복사한 코드를 확인하세요.")
        }
        do {
            let data = try await send("POST", path: path, body: JSONEncoder().encode(fields))
            return try AccountHTTP.decode(T.self, from: data)
        } catch AccountError.notFound {
            if fields["code"] != nil { throw WorkspaceIssue("잘못되었거나 만료된 초대 코드입니다.") }
            throw WorkspaceIssue("공동 조직에 접근할 수 없습니다. 조직과 서버 버전을 확인하세요.")
        } catch AccountError.rejected(409) {
            if fields["code"] != nil { throw WorkspaceIssue("이미 가입한 조직입니다.") }
            throw WorkspaceIssue("공동 조직 생성 요청이 이전 요청과 다릅니다.")
        } catch AccountError.rejected(507) {
            throw WorkspaceIssue("가입할 수 있는 조직 수나 조직의 멤버 수 한도에 도달했습니다.")
        }
    }
}
