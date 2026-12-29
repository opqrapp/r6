import AppKit

@MainActor
func checkAccountMenu(in directory: URL) throws {
    checkAccountBadge()
    let defaults = UserDefaults.standard
    let layout = defaults.object(forKey: SidebarLayoutModel.defaultsKey)
    defer { defaults.set(layout, forKey: SidebarLayoutModel.defaultsKey) }
    SidebarLayoutModel().save()
    let store = try WorkspaceStore(url: directory.appendingPathComponent("계정.r6workspace"), create: true)
    defer { clearNavigationHistory(store) }
    _ = try store.create(.document, name: "원고", parent: nil)
    let owner = WorkspaceWindow(store: store)
    try owner.start()
    let window = owner.window!
    defer { window.close() }
    window.setContentSize(window.contentMinSize)
    let root = window.contentView!
    let account = owner.detail.account
    func items() -> [AccountMenuRow] { account.popup!.subviews.compactMap { $0 as? AccountMenuRow } }
    func click(_ title: String) {
        guard let item = items().first(where: { $0.title == title }) else { preconditionFailure(title) }
        item.performClick(nil)
    }
    func open() {
        precondition(account.popup == nil)
        account.performClick(nil)
        let menu = account.popup!
        root.layoutSubtreeIfNeeded()
        precondition(root.bounds.contains(menu.frame) && menu.frame.maxX == root.bounds.maxX - 10)
        precondition(menu.frame.maxY == root.bounds.maxY - WorkspaceTitlebar.height)
        precondition(menu.frame.minY > owner.rail.right.bounds.height)
    }
    open()
    precondition(account.badge == nil && items().map(\.title) == ["설정…", "화면 모드"])
    account.performClick(nil)
    precondition(account.popup == nil)

    let api = AccountAPI(server: "http://127.0.0.1:8787", userID: UUID().uuidString, sessionToken: "")
    let group = AccountOrganization(id: UUID().uuidString, name: "개인", role: "admin")
    let profile = AccountProfile(userID: api.userID, email: "me@example.invalid",
                                 personalOrganizationID: group.id, organizations: [group])
    let library = try WorkspaceLibrary(api: api, profile: profile, offline: true, applicationSupport: directory)
    let key = AccountBadge(profile: profile, server: api.server).key
    defer { defaults.removeObject(forKey: key) }
    owner.panel.configureExplorer(library: library, currentID: group.id)
    precondition(account.badge?.name == "me" && account.toolTip?.contains(profile.email) == true)
    window.makeFirstResponder(owner.editor)
    let before = owner.paneLayout
    open()
    precondition(items().map(\.title) == ["me", "설정…", "화면 모드", "조직 관리", "로그아웃…"])
    click("화면 모드")
    precondition(items().map(\.title) == ["화면 모드", "시스템 설정 따르기", "라이트", "다크"])
    account.popup!.cancelOperation(nil)
    click("로그아웃…")
    precondition(items().last?.title == "이 Mac에서 로그아웃")
    click("취소")
    account.popup!.cancelOperation(nil)
    precondition(account.popup == nil && window.firstResponder === owner.editor)
    open()
    click("me")
    let edit = account.popup!.subviews.compactMap { $0 as? InlineNameEditor }.first!
    let field = edit.field.currentEditor() as! NSTextView
    field.selectAll(nil)
    field.insertText("여울", replacementRange: NSRange(location: NSNotFound, length: 0))
    account.dismiss()
    precondition(account.badge?.name == "me")
    open()
    click("me")
    let draft = account.popup!.subviews.compactMap { $0 as? InlineNameEditor }.first!
    precondition(draft.field.stringValue == "여울")
    draft.submit()
    precondition(items().first?.title == "여울" && account.badge?.initial == "여" && account.photo == nil)
    account.dismiss()
    precondition(AccountBadge(profile: profile, server: api.server) == account.badge)
    precondition(AccountBadge(profile: profile, server: "http://127.0.0.1:8788").name == "me")

    owner.hidePanel(.pins)
    open()
    click("설정…")
    precondition(owner.isPanelVisible(.settings) && account.popup == nil)
    open()
    click("조직 관리")
    precondition(owner.isPanelVisible(.organizations) && account.popup == nil)
    open()
    click("조직 관리")
    precondition(owner.isPanelVisible(.organizations) && owner.paneLayout == before)
    print("사용자 메뉴의 열기·닫기, 계정별 프로필과 초안, 설정·조직 패널 연결 검사 통과")
}
