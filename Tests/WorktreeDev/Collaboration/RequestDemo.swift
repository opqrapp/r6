import Foundation

/// Only the requests demo links a server with the matching in-memory model endpoint.
@MainActor
enum RequestDemo {
    static let title = "파도파도 할당 데모"
    static let people = ["mina", "jun", "yuna", "tae"]
    private static let roles = [
        ("기획자", "demo-planner"),
        ("에디터", "demo-editor"),
        ("검토자", "demo-reviewer")
    ]

    static func open(owner: WorkspaceLibrary, teammates: [WorkspaceLibrary]) async throws -> (OpenWorkspace, String) {
        let name = "제품팀 데모"
        let group: AccountOrganization
        if let existing = owner.profile.organizations.first(where: {
            $0.role == "admin" && $0.id != owner.profile.personalOrganizationID && $0.name == name
        }) {
            group = existing
        } else {
            group = try await owner.api.createOrganization(name: name)
            try await owner.refresh()
        }
        // Preserve edits, including any later removals, across launches.
        if let existing = owner.choices.first(where: { $0.organizationID == group.id }) {
            let workspace = try await owner.openChoice(existing)
            guard let document = try workspace.store.entries().first(where: { $0.kind == .document }) else {
                throw SyncFailure.invalid
            }
            return (workspace, document.id)
        }

        let members = try await owner.api.organizationMembers(group.id)
        for peer in teammates where !members.contains(where: { $0.userID == peer.api.userID }) {
            let invite = try await owner.api.inviteOrganizationMember(peer.profile.email, to: group.id)
            try await peer.api.acceptInvitation(invite)
        }
        let agents = try await owner.api.organizationAgents(group)
        for (name, model) in roles where !agents.contains(where: { $0.name == name }) {
            let input = try OrganizationAgentInput(name: name, baseURL: "https://demo.invalid/v1",
                                                   model: model, prompt: "", token: "demo-only-local-token",
                                                   replacing: nil)
            _ = try await owner.api.changeAgent(.save(input, replacing: nil), in: group)
        }
        let workspace = try await owner.create(name: "제품 출시 준비", organizationID: group.id)
        let store = workspace.store
        guard let document = try store.entries().first(where: { $0.kind == .document }) else {
            throw SyncFailure.invalid
        }
        try store.update(document.id, name: "제품 회의 · 할당과 에이전트", parent: nil)
        _ = try store.save(document.id, revision: store.load(document.id).revision, rows: sample)
        return (workspace, document.id)
    }

    private static let sample = [
        line("제품 출시 회의"),
        line("이번 주 할 일"),
        line("첫 화면 시안 검토하기", 1),
        line("새 사용자를 위한 안내 문구 다듬기", 1),
        line("베타 테스트 일정 정하기", 1),
        line("사용성 테스트 참가자 모집하기", 1),
        line("테스트 방법"),
        line("할 일 끝에 공백과 @를 입력하고 jun을 선택해 보세요.", 1),
        line("오른쪽 창에서 준의 인박스를 확인하세요.", 1),
        line("에이전트를 선택하면 행 아래에 지시문을 쓸 수 있어요.", 1),
        line("Return으로 보내면 역할에 맞는 예시 답글이 달립니다.", 1)
    ]

    private static func line(_ text: String, _ depth: Int = 0) -> WorkspaceRow {
        WorkspaceRow(depth: depth, content: [.init(type: .text, text: text)])
    }
}
