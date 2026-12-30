import Foundation

// The secure token is passed straight to OrganizationAgentInput on save.
// It must never be included in a row, draft, workspace or preference.
struct AgentDraft {
    let original: OrganizationAgent?
    var name: String
    var baseURL: String
    var model: String
    var prompt: String

    init(_ agent: OrganizationAgent?) {
        original = agent
        name = agent?.name ?? ""
        baseURL = agent?.baseURL ?? ""
        model = agent?.model ?? ""
        prompt = agent?.prompt ?? ""
    }

    mutating func edit(_ command: UInt64, value: String) throws {
        switch command {
        case 210: break
        case 211: name = value
        case 212:
            guard let url = URLComponents(string: value, encodingInvalidCharacters: false),
                  url.scheme == "https", url.user == nil, url.password == nil, url.query == nil,
                  url.fragment == nil, url.host?.isEmpty == false, url.port == nil || url.port == 443,
                  value.utf8.count <= 1024 else { throw WorkspaceIssue("공개 HTTPS 주소를 입력하세요.") }
            baseURL = value
            while baseURL.hasSuffix("/") { baseURL.removeLast() }
        case 213: model = value
        case 214: prompt = value == "지우기" ? "" : value
        default: throw AccountError.invalid
        }
    }

    func rows(_ group: AccountOrganization, target: UInt64) -> [DesktopRow] {
        var rows = [
            DesktopRow(group.name, "조직 구성원이 이 에이전트를 호출할 수 있습니다."),
            DesktopRow("이름…", name, op: 211, a: target),
            DesktopRow("API 기본 주소…", baseURL, op: 212, a: target),
            DesktopRow("모델 ID…", model, op: 213, a: target),
            DesktopRow("지침…", prompt, op: 214, a: target)
        ]
        if !name.isEmpty && !baseURL.isEmpty && !model.isEmpty {
            if original?.baseURL == baseURL {
                rows.append(DesktopRow("기존 토큰으로 설정 저장…", name, op: 215, a: target))
            }
            rows.append(DesktopRow("새 토큰 입력 후 저장…", baseURL, op: 219, a: target))
        }
        if let original {
            rows.append(DesktopRow("저장된 설정으로 비공개 테스트…", original.baseURL ?? "", op: 217, a: target))
            rows.append(DesktopRow("‘\(original.name)’ 삭제…", "호출이 중단되며 기존 답글은 남습니다.", op: 216, a: target))
        }
        rows.append(DesktopRow("취소", "변경 사항 버리기", op: 146))
        return rows
    }
}

extension DesktopService {
    func agentAction(_ request: DesktopRequest, draft: AgentDraft, group: AccountOrganization,
                     panel: OrganizationPanel, library: WorkspaceLibrary) async throws -> [DesktopRow] {
        var edit = draft
        if (210...214).contains(request.command) {
            do {
                try edit.edit(request.command, value: request.text)
            } catch {
                return [DesktopRow(error.localizedDescription)] + draft.rows(group, target: request.target)
            }
            let target = panel.only(.agent(group, edit), id: issueID())
            return edit.rows(group, target: target)
        }

        let agents = try await library.api.organizationAgents(group)
        try panel.check(self, library: library)
        if let original = draft.original {
            guard agents.contains(where: { $0.id == original.id && $0.revision == original.revision })
            else { throw WorkspaceIssue("에이전트 설정이 바뀌었습니다. 목록을 다시 확인하세요.") }
        }
        switch request.command {
        case 217:
            guard let original = draft.original else { throw AccountError.invalid }
            let answer = try await library.api.testAgent(original, in: group, text: request.text)
            try panel.check(self, library: library)
            return [DesktopRow(original.name + " · 비공개 테스트", answer)] + draft.rows(group, target: request.target)
        case 216:
            guard let original = draft.original, request.text == original.name else {
                throw WorkspaceIssue("에이전트 이름을 다시 확인하세요.")
            }
            _ = try await library.api.changeAgent(.delete(original), in: group)
            return panel.finished("에이전트를 삭제했습니다.", name: original.name)
        case 215, 219:
            guard request.command == 219 ? !request.text.isEmpty : request.text == "저장" else {
                throw WorkspaceIssue("입력한 값을 다시 확인하세요.")
            }
            let input: OrganizationAgentInput
            do {
                input = try OrganizationAgentInput(name: draft.name, baseURL: draft.baseURL, model: draft.model,
                                                   prompt: draft.prompt, token: request.command == 219 ? request.text : "",
                                                   replacing: draft.original)
                guard !agents.contains(where: { $0.name == input.name && $0.id != draft.original?.id }) else {
                    throw WorkspaceIssue("같은 이름의 에이전트가 있습니다.")
                }
            } catch {
                return [DesktopRow(error.localizedDescription)] + draft.rows(group, target: request.target)
            }
            _ = try await library.api.changeAgent(.save(input, replacing: draft.original), in: group)
            return panel.finished("에이전트 설정을 저장했습니다.", name: input.name)
        default: throw AccountError.invalid
        }
    }
}
