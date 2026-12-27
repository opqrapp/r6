import AppKit

@MainActor
func checkSeededOrganizations(_ seed: UInt64) throws {
    var random = EditRandom(state: seed)
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let personal = AccountOrganization(id: UUID().uuidString, name: "개인", role: "admin")
    let team = AccountOrganization(id: UUID().uuidString, name: "편집팀", role: "admin")
    let profile = AccountProfile(userID: UUID().uuidString, email: "owner@example.invalid",
                                 personalOrganizationID: personal.id, organizations: [personal, team])
    let api = AccountAPI(server: "localhost", userID: profile.userID, sessionToken: "test")
    let library = try WorkspaceLibrary(api: api, profile: profile, offline: false, applicationSupport: root)
    let store = try WorkspaceStore(url: root.appending(component: "조직.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    let key = SidebarLayoutModel.defaultsKey
    let saved = UserDefaults.standard.object(forKey: key)
    defer { UserDefaults.standard.set(saved, forKey: key) }
    let owner = WorkspaceWindow(store: store)
    let window = owner.window!
    defer { window.close() }
    try owner.start()
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.orderBack(nil)
    let panel = owner.panel
    panel.explorerLibrary = library
    let view = panel.organizations
    let member = OrganizationMember(userID: api.userID, email: profile.email, role: "admin")
    let data = Data("""
        {"id":"\(UUID().uuidString)","name":"교정","revision":"\(UUID().uuidString)",
         "baseURL":"https://model.example.invalid/v1","model":"test"}
        """.utf8)
    let agent = try JSONDecoder().decode(OrganizationAgent.self, from: data)

    func open() {
        owner.movePanel(.organizations, to: .full(random.pick([.left, .right])))
        // Supply the roster synchronously, cancelling the scheduled read before it starts.
        view.show([member], in: team.id, library: library, agents: .success([agent]))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    func hide() {
        if random.pick([true, false]) { owner.hidePanel(.organizations) }
        else { owner.toggleNavigation(nil) }
    }

    func warnsOfAgentEdits() -> Bool {
        let alert = SyncServer.beta.switchAlert(from: .prod, forLink: false,
                                               discardingInvitations: view.hasInvitationDrafts,
                                               discardingAgentEdits: !view.agentEdits.isEmpty)
        return alert.informativeText.contains("에이전트 설정 초안")
    }

    let title = random.pick(["편집자", "초안 검토", "검토 📝"])
    let target = OrganizationSidebar.Target(library: library, group: team, member: nil, agent: agent)
    open()
    view.beginAgentEdit(target)
    guard let settings = view.draft?.popover, settings.isShown,
          let name = settings.form.subviews.compactMap({ $0 as? NSTextField }).first(where: {
              $0.accessibilityLabel() == "표시 이름"
          }), let field = settings.form.subviews.compactMap({ $0 as? NSSecureTextField }).first else {
        throw WorkspaceIssue("시드 \(seed) 에이전트 설정이 열리지 않았습니다.")
    }
    name.stringValue = title
    field.stringValue = "test-only"
    hide()
    guard warnsOfAgentEdits() else {
        throw WorkspaceIssue("시드 \(seed) 서버 전환 시 닫힌 설정 초안이 사라진다는 안내가 없습니다.")
    }
    open()
    view.beginAgentEdit(target)
    guard let reopened = view.draft?.popover, reopened.isShown, field.stringValue.isEmpty,
          reopened.form.edits?.name == title, try reopened.form.input().token == nil else {
        throw WorkspaceIssue("시드 \(seed) 설정을 다시 열 때 이름이 사라지거나 토큰이 남았습니다.")
    }
    reopened.cancelOperation(nil)
    view.beginAgentEdit(target)
    guard let unchanged = view.draft?.popover, unchanged.isShown else { throw SyncFailure.invalid }
    unchanged.performClose(nil)
    guard view.draft == nil, !warnsOfAgentEdits() else {
        throw WorkspaceIssue("시드 \(seed) 바꾸지 않은 에이전트 설정에 서버 전환 경고가 남았습니다.")
    }

    var completion: ((Error?) -> Void)?
    panel.onInlineAction = { _, done in completion = done }
    let email = "guest@example.invalid"
    let message = random.pick(["초대합니다", "회의\n안건", "📚 함께 읽기"])
    for success in [false, true] {
        view.startInvitation(in: team)
        guard let popover = view.composing?.popover, popover.isShown else {
            throw WorkspaceIssue("시드 \(seed) 멤버 초대가 열리지 않았습니다.")
        }
        if success {
            guard popover.emailField.stringValue == email, popover.messageField.string == message else {
                throw WorkspaceIssue("시드 \(seed) 전송에 실패한 초대의 초안이 사라졌습니다.")
            }
        } else {
            popover.emailField.stringValue = email
            popover.messageField.string = message
        }
        popover.sendButton.performClick(nil)
        guard let finish = completion, popover.isBusy else { throw SyncFailure.invalid }
        completion = nil
        view.setSaving(true)
        hide()
        view.setSaving(false)
        finish(success ? nil : SyncFailure.busy)
        open()
        guard view.hasInvitationDrafts != success else {
            throw WorkspaceIssue("시드 \(seed) 전송 중 패널을 닫은 뒤 초대 초안 상태가 잘못됐습니다. 성공 \(success)")
        }
    }
    print("시드 \(seed) 조직 패널 이동, 에이전트 설정 복원, 초대 실패와 성공 검사 통과")
}
