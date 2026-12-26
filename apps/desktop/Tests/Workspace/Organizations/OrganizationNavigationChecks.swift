import AppKit

@MainActor
func checkOrganizationNavigation(_ app: WorkspaceApplication, owner: WorkspaceWindow,
                                 group: AccountOrganization) async throws {
    guard let window = owner.window else { throw SyncFailure.invalid }
    let panel = owner.panel
    let view = panel.organizations
    let document = NSMenuItem(title: "새 문서", action: #selector(WorkspaceApplication.newDocumentHere(_:)),
                              keyEquivalent: "n")
    let folder = NSMenuItem(title: "새 폴더", action: #selector(WorkspaceWindow.newWorkspaceFolder(_:)),
                            keyEquivalent: "n")
    guard !owner.validateMenuItem(folder), NSApp.mainWindow !== window || !app.validateMenuItem(document) else {
        throw WorkspaceIssue("다른 조직을 둘러볼 때 현재 공간의 새 문서·폴더 명령이 활성화됐습니다.")
    }

    func escape() throws {
        guard let input = panel.search.currentEditor() as? NSTextView else { throw SyncFailure.invalid }
        input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    }
    owner.quickMove(nil)
    owner.quickMove(nil)
    try escape()
    await view.reading?.value
    guard owner.visiblePanel == .organizations, view.selected == group, view.canChange,
          window.firstResponder === owner.editor else {
        throw WorkspaceIssue("빠른 이동을 취소한 뒤 선택한 조직과 편집 위치로 돌아오지 못했습니다.")
    }

    owner.toggleNavigation(nil)
    owner.quickMove(nil)
    try escape()
    guard owner.visiblePanel == nil, !owner.temporarilyRevealed, view.members.isEmpty else {
        throw WorkspaceIssue("접힌 조직 패널에서 잠깐 검색한 뒤 패널이 펼쳐진 채로 남았습니다.")
    }
    owner.toggleNavigation(nil)
    await view.reading?.value
    guard owner.visiblePanel == .organizations, view.selected == group, view.canChange else {
        throw WorkspaceIssue("패널을 다시 열자 검색 전에 고른 조직이 사라졌습니다.")
    }
}
