import Foundation

// This is an outline item. Only administrators receive the three configuration fields.
final class OrganizationAgent: NSObject, Decodable, Sendable {
    let id: String
    let name: String
    let revision: String
    let baseURL: String?
    let model: String?
    let prompt: String?

    func validate(admin: Bool) throws {
        guard UUID(uuidString: id)?.uuidString == id,
              UUID(uuidString: revision)?.uuidString == revision,
              WorkspaceLibrary.isValidName(name), !name.unicodeScalars.contains("@") else {
            throw AccountError.invalid
        }
        if admin {
            guard let baseURL, (1...1024).contains(baseURL.utf8.count),
                  let model, (1...256).contains(model.utf8.count),
                  (prompt?.utf8.count ?? 0) <= 8192 else { throw AccountError.invalid }
        } else if baseURL != nil || model != nil || prompt != nil {
            throw AccountError.invalid
        }
    }
}

struct OrganizationAgentInput: Encodable, Sendable {
    let name: String
    let baseURL: String
    let model: String
    let prompt: String
    let token: String?
    let revision: String?

    init(name: String, baseURL: String, model: String, prompt: String, token: String,
         replacing previous: OrganizationAgent?) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let title = trimmed.applyingTransform(StringTransform("NFC"), reverse: false),
              WorkspaceLibrary.isValidName(title), !title.unicodeScalars.contains("@") else {
            throw WorkspaceIssue("이름은 180바이트 이내로 입력하세요. 점으로 시작하거나 @, /, \\, : 기호를 쓸 수 없습니다.")
        }
        var address = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.utf8.count <= 1024,
              let url = URLComponents(string: address, encodingInvalidCharacters: false),
              url.scheme == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.port == nil || url.port == 443 else {
            throw WorkspaceIssue("API 기본 주소에 공개 HTTPS 주소를 입력하세요. 예를 들어 https://api.openai.com/v1 형식입니다.")
        }
        while address.hasSuffix("/") { address.removeLast() }
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...256).contains(model.utf8.count),
              model.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else {
            throw WorkspaceIssue("모델 ID는 공백 없이 256바이트 이내로 입력하세요.")
        }
        guard prompt.utf8.count <= 8192 else { throw WorkspaceIssue("지침은 8,192바이트 이내로 입력하세요.") }
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty || previous?.baseURL == address else {
            throw WorkspaceIssue(previous == nil ? "API 토큰을 입력하세요." : "주소를 바꾸려면 API 토큰을 다시 입력하세요.")
        }
        guard token.utf8.count <= 4096, token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw WorkspaceIssue("API 토큰은 공백 없이 영문, 숫자, 기호로 4,096자 이내로 입력하세요.")
        }
        self.name = title
        self.baseURL = address
        self.model = model
        self.prompt = prompt
        self.token = token.isEmpty ? nil : token
        revision = previous?.revision
    }
}

enum OrganizationAgentChange {
    case save(OrganizationAgentInput, replacing: OrganizationAgent?)
    case delete(OrganizationAgent)
}

extension AccountAPI {
    func organizationAgents(_ group: AccountOrganization) async throws -> [OrganizationAgent] {
        let data = try await agentRequest("GET", in: group)
        return try checkedAgents(data, in: group)
    }

    func changeAgent(_ change: OrganizationAgentChange, in group: AccountOrganization) async throws -> [OrganizationAgent] {
        guard group.role == "admin" else { throw AccountError.invalid }
        let data: Data
        switch change {
        case .save(let input, let previous):
            guard input.revision == previous?.revision else { throw AccountError.invalid }
            data = try await agentRequest(previous == nil ? "POST" : "PUT", in: group, agent: previous,
                                          body: JSONEncoder().encode(input))
        case .delete(let agent):
            let query = [URLQueryItem(name: "revision", value: agent.revision)]
            data = try await agentRequest("DELETE", in: group, agent: agent, query: query)
        }
        return try checkedAgents(data, in: group)
    }

    func testAgent(_ agent: OrganizationAgent, in group: AccountOrganization, text: String) async throws -> String {
        struct Response: Decodable { let text: String }
        guard group.role == "admin" else { throw AccountError.invalid }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...8192).contains(text.utf8.count) else {
            throw WorkspaceIssue("테스트할 메시지를 8,192바이트 이내로 입력하세요.")
        }
        let body = try JSONEncoder().encode(["text": text, "revision": agent.revision])
        let data = try await agentRequest("POST", in: group, agent: agent, test: true, body: body)
        let answer = try AccountHTTP.decode(Response.self, from: data).text
        guard !answer.isEmpty else { throw AccountError.invalid }
        return answer
    }

    private func checkedAgents(_ data: Data, in group: AccountOrganization) throws -> [OrganizationAgent] {
        struct Directory: Decodable { let agents: [OrganizationAgent] }
        let agents = try AccountHTTP.decode(Directory.self, from: data).agents
        guard agents.count <= 32, Set(agents.map(\.id)).count == agents.count else { throw AccountError.invalid }
        for agent in agents { try agent.validate(admin: group.role == "admin") }
        return agents
    }

    private func agentRequest(_ method: String, in group: AccountOrganization, agent: OrganizationAgent? = nil,
                              test: Bool = false, query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        guard group.role == "admin" || group.role == "member" else { throw AccountError.invalid }
        var path = try organizationPath(group.id) + "/agents"
        if let agent {
            try agent.validate(admin: true)
            path += "/" + agent.id
        }
        if test { path += "/test" }
        do {
            return try await send(method, path: path, query: query, body: body)
        } catch AccountError.notFound {
            throw WorkspaceIssue("에이전트를 찾을 수 없습니다. 조직을 새로 고치고 서버가 에이전트를 지원하는지 확인하세요.")
        } catch AccountError.rejected(403) {
            throw WorkspaceIssue("조직 관리자만 에이전트를 관리할 수 있습니다.")
        } catch AccountError.rejected(400) {
            throw WorkspaceIssue("에이전트의 이름과 공개 HTTPS 주소, 모델 ID, 토큰을 확인하세요.")
        } catch AccountError.rejected(409) {
            throw WorkspaceIssue("같은 이름의 에이전트가 있거나 설정이 변경되었습니다. 목록을 새로 고쳐 주세요.")
        } catch AccountError.rejected(413) {
            throw WorkspaceIssue("지침과 메시지 길이를 확인하세요.")
        } catch AccountError.rejected(502) {
            throw WorkspaceIssue("모델에 연결하지 못했습니다. API 주소와 모델 ID, 토큰을 확인하세요.")
        } catch AccountError.rejected(503) {
            throw WorkspaceIssue("서버에서 에이전트를 사용할 수 없습니다. 서버의 토큰 보관 설정을 확인하세요.")
        } catch AccountError.workspaceLimit {
            throw WorkspaceIssue("조직당 에이전트는 32개까지 추가할 수 있습니다.")
        }
    }
}
