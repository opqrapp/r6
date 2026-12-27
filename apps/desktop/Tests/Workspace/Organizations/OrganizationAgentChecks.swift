import AppKit

func checkOrganizationAgentInput() throws {
    let address = "https://model.example.invalid/v1"
    let settings = ["id": UUID().uuidString, "name": "리뷰", "revision": UUID().uuidString,
                    "baseURL": address, "model": "test", "prompt": "한 문장으로 요약하세요."]
    let saved = try AccountHTTP.decode(OrganizationAgent.self, from: JSONEncoder().encode(settings))
    try saved.validate(admin: true)
    do {
        try saved.validate(admin: false)
        throw SyncFailure.invalid
    } catch AccountError.invalid {}

    func input(_ url: String, token: String = "", previous: OrganizationAgent? = nil) throws -> OrganizationAgentInput {
        try OrganizationAgentInput(name: "  리뷰 ", baseURL: url, model: "test", prompt: "새 지침",
                                   token: token, replacing: previous)
    }
    let keep = try input(address + "/", previous: saved)
    let value = try AccountHTTP.decode([String: String].self, from: JSONEncoder().encode(keep))
    guard value["token"] == nil, value["name"] == saved.name, value["baseURL"] == saved.baseURL,
          value["revision"] == saved.revision, value["prompt"] == "새 지침" else { throw SyncFailure.invalid }
    let replacement = try input(address + "/replacement", token: "new", previous: saved)
    guard replacement.token == "new", replacement.revision == saved.revision else { throw SyncFailure.invalid }
    for (url, token, previous) in [(address, "", nil), (address + "/new", "", saved),
                                   (address, "bad token", nil), (address + "?key=abc", "test", nil),
                                   ("http://model.example.invalid/v1", "test", nil)] {
        do {
            _ = try input(url, token: token, previous: previous)
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
    }
}

@MainActor
func checkOrganizationAgents(_ view: OrganizationSidebar, window: NSWindow, group: AccountOrganization,
                             library: WorkspaceLibrary) async throws {
    try checkOrganizationAgentInput()
    guard let branch = view.branch(for: group), branch.agents.isEmpty else { throw SyncFailure.invalid }
    let original = view.members(in: group)
    let endpoint = "https://model.example.invalid/v1"
    let guidance = "한국어로 답하세요.\n짧은 문장을 사용하세요."

    func field<T: NSView>(_ title: String, as type: T.Type) async throws -> T {
        if view.draft == nil {
            try await eventuallyShared("비공개 테스트 창") { window.attachedSheet?.isVisible == true }
        }
        window.contentView?.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> T? {
            if let item = view as? T, item.accessibilityLabel() == title { return item }
            for child in view.subviews {
                if let item = find(child) { return item }
            }
            return nil
        }
        let content = view.draft?.editor as? OrganizationAgentForm ?? window.attachedSheet?.contentView
        guard let content, let item = find(content), item.bounds.width >= 100, item.bounds.height > 8 else {
            throw WorkspaceIssue("에이전트 입력 항목을 확인하세요. " + title)
        }
        return item
    }

    try performOrganizationAction(view.menu(for: group), "에이전트 추가…")
    let name = try await field("표시 이름", as: NSTextField.self)
    let url = try await field("API 기본 주소", as: NSTextField.self)
    let model = try await field("모델 ID", as: NSTextField.self)
    let token = try await field("API 토큰", as: NSSecureTextField.self)
    let prompt = try await field("시스템 프롬프트", as: NSTextView.self)
    checkAppFont(name.font, size: NSFont.systemFontSize, hangul: "NanumSquareNeo-bRg")
    name.stringValue = "팀 도우미"
    url.stringValue = endpoint
    model.stringValue = "test"
    token.stringValue = "test-only"
    prompt.string = guidance
    guard let form = view.draft?.editor as? OrganizationAgentForm, form.isDescendant(of: view.tree),
          form.confirm.title == "추가", window.attachedSheet == nil else { throw SyncFailure.invalid }
    form.confirm.performClick(nil)
    try await eventuallyShared("에이전트 추가") { branch.agents.count == 1 && view.canChange(group) }
    guard let agent = branch.agents.first, agent.name == "팀 도우미", agent.baseURL == endpoint,
          agent.model == "test", agent.prompt == guidance, view.members(in: group) == original,
          view.tree.row(forItem: agent) >= 0,
          let row = view.tree.view(atColumn: 0, row: view.tree.row(forItem: agent), makeIfNecessary: true),
          row.toolTip?.contains("AI 에이전트") == true else { throw SyncFailure.invalid }

    try performOrganizationAction(view.menu(for: group, agent: agent), "에이전트 설정…")
    let edit = try await field("표시 이름", as: NSTextField.self)
    let secret = try await field("API 토큰", as: NSSecureTextField.self)
    guard edit.stringValue == agent.name, secret.stringValue.isEmpty else { throw SyncFailure.invalid }
    edit.stringValue = "검토자"
    guard let draft = view.draft, let settings = draft.editor as? OrganizationAgentForm,
          view.tree.row(forItem: draft) == view.tree.row(forItem: agent) + 1,
          settings.confirm.title == "저장", window.attachedSheet == nil else { throw SyncFailure.invalid }
    settings.confirm.performClick(nil)
    try await eventuallyShared("에이전트 수정") { branch.agents.first?.name == "검토자" && view.canChange(group) }
    guard let next = branch.agents.first, next.id == agent.id, next.revision != agent.revision,
          next.prompt == guidance, view.menu(for: group, agent: agent) == nil else { throw SyncFailure.invalid }

    // Never send a real model request in the desktop UI checks.
    try performOrganizationAction(view.menu(for: group, agent: next), "비공개 테스트…")
    _ = try await field("테스트 메시지", as: NSTextView.self)
    let output = try await field("모델 답변", as: NSTextView.self)
    guard !output.isEditable, output.string.isEmpty else { throw SyncFailure.invalid }
    try await answerOrganizationSheet(window, "닫기")

    view.reloadMembers(of: group, library: library)
    await branch.reading?.value
    try performOrganizationAction(view.menu(for: group, agent: next), "에이전트 삭제…")
    try await answerOrganizationSheet(window, "에이전트 삭제")
    try await eventuallyShared("에이전트 삭제") { branch.agents.isEmpty && view.canChange(group) }
    guard try await library.api.organizationAgents(group).isEmpty, view.members(in: group) == original else {
        throw SyncFailure.invalid
    }
    print("조직 에이전트 추가·수정·삭제, 토큰 보호와 비공개 테스트 창 통과")
}
