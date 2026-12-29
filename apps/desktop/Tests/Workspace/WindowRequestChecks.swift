import AppKit

@MainActor
func checkWindowRequests(_ app: WorkspaceApplication) async throws {
    await app.operation?.value
    await app.catalogRefresh?.value
    guard let library = app.current, app.windows.count == 1, let home = app.windows.first,
          let editor = home.editor, let document = home.currentID else { throw SyncFailure.invalid }
    let text = editor.string
    let tab = home.paneLayout.activeTab!.id
    let editable = editor.isEditable
    try home.openPaneTab(document)
    precondition(home.paneLayout.activeTab?.id == tab && home.editor === editor)
    guard let detached = home.detachTab(tab, at: CGPoint(x: 400, y: 520)),
          app.windows.count == 2, app.windows.last === detached, detached.lease === home.lease,
          detached.editor === editor, detached.editor?.isEditable == editable,
          detached.currentID == document, home.paneLayout.group(for: tab) == nil,
          detached.transferTab(tab, to: home, at: 0), app.windows.count == 1,
          app.windows.first === home else { throw WorkspaceIssue("계정에 연결된 창 사이의 탭 이동 실패") }
    precondition(home.editor === editor && home.paneLayout.activeTab?.id == tab)
    let other = try await library.create(name: "여러 창 열기", organizationID: library.profile.personalOrganizationID).store
    app.application(NSApp, open: [home.store.url, other.url])
    await app.operation?.value
    await app.catalogRefresh?.value
    guard app.windows.count == 2, app.windows.first === home, let second = app.windows.last,
          second.store.id == other.id, second.window?.isVisible == true else {
        throw WorkspaceIssue("이미 열린 패키지 뒤의 워크스페이스가 열리지 않았습니다.")
    }
    try await checkCrossWindowTabs(app, from: home, other: second)
    second.window?.performClose(nil)

    // Deliver each command before yielding the main actor to the organization write.
    func reopen(_ owner: WorkspaceWindow, creating name: String, request: () -> Void) async throws -> WorkspaceWindow {
        owner.panel.onExplorerAction?(.manage(.create(name)))
        guard let pending = app.operation else { throw SyncFailure.invalid }
        owner.window?.performClose(nil)
        guard app.windows.isEmpty else { throw SyncFailure.invalid }
        request()
        await pending.value
        await app.operation?.value
        await app.catalogRefresh?.value
        guard let group = library.profile.organizations.first(where: { $0.name == name }),
              app.windows.count == 1, let restored = app.windows.first, restored.window?.isVisible == true,
              restored.store.id == home.store.id, restored.currentID == document,
              restored.editor?.isEditable == true, restored.editor?.string == text else {
            throw WorkspaceIssue("조직 생성 중 닫힌 마지막 창을 다시 열지 못했습니다. " + name)
        }
        restored.panel.onExplorerAction?(.manage(.delete(group)))
        await app.operation?.value
        guard !library.profile.organizations.contains(group) else { throw SyncFailure.invalid }
        return restored
    }

    let restored = try await reopen(home, creating: "다시 열기 검사") {
        for _ in 0..<2 { _ = app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false) }
    }
    let reopened = try await reopen(restored, creating: "새 문서 검사") { app.newDocumentHere(nil) }
    print("이미 열린 패키지와 함께 여러 창 열기, 조직 변경 중 마지막 창 닫기와 재열기·새 문서 통과")
    try await checkOpenAfterFailure(app, home: reopened, other: other)
}

@MainActor
private func checkCrossWindowTabs(_ app: WorkspaceApplication, from home: WorkspaceWindow,
                                  other: WorkspaceWindow) async throws {
    guard let choice = app.current?.choices.first(where: { $0.id == other.remoteID }),
          let existing = other.activeEntry, let initial = home.paneLayout.activeTab?.id,
          let otherTab = other.paneLayout.activeTab?.id else { throw SyncFailure.invalid }
    let sibling = try other.store.create(.document, name: "다른 창에서 열 자료", parent: nil)
    try other.refresh()
    let before = home.paneLayout
    home.sidebar.onSpaceAction?(choice, .open, sibling, false)
    await app.operation?.value
    guard let preview = home.paneLayout.previewTabID, home.currentID == sibling.id,
          home.paneLayout.tabIDs == [initial, preview], other.currentID == existing.id,
          home.store === other.store, home.lease === other.lease else {
        throw WorkspaceIssue("같은 공간의 다른 문서가 열려 있다는 이유로 창이 바뀌었습니다.")
    }
    home.performPaneAction(.selectTab(initial))
    home.sidebar.onSpaceAction?(choice, .keepOpen, existing, false)
    await app.operation?.value
    guard home.paneLayout.activeTab?.id == initial, home.paneLayout.previewTabID == preview,
          other.paneLayout.tabIDs == [otherTab], other.paneLayout.previewTabID == nil else {
        throw WorkspaceIssue("다른 창에서 열린 문서를 다시 선택했을 때 기존 탭을 유지하지 못했습니다.")
    }
    home.performPaneAction(.closeTab(preview))
    guard home.paneLayout == before, app.windows.count == 2 else { throw SyncFailure.invalid }

    let otherStore = other.store
    let pane = other.paneLayout.activePane
    other.paneView.tabBar.addDocument.performClick(nil)
    await app.operation?.value
    guard home.paneLayout == before, other.paneLayout.activePane == pane,
          other.paneLayout.tabIDs.first == otherTab, other.space === home.space,
          let id = other.currentID, other.current?.isPrivateTab == true,
          let draft = other.space.draft(id), let folder = draft.parent.flatMap(other.space.draft),
          folder.kind == .folder, folder.name == "초안", other.sidebar.selection?.id == id,
          other.window?.firstResponder === other.editor, try otherStore.existingPrivateTabStore()?.privateRevision(id) == nil else {
        throw WorkspaceIssue("다른 창에서 생성한 초안이 현재 패널과 개인 기본 공간에 열리지 않았습니다.")
    }
    other.activateTab(otherTab)
}

@MainActor
private func checkOpenAfterFailure(_ app: WorkspaceApplication, home: WorkspaceWindow,
                                   other: WorkspaceStore) async throws {
    guard let link = DocumentLink(document: UUID().uuidString, key: String(repeating: "0", count: 64)),
          let url = URL(string: link.string) else { throw SyncFailure.invalid }
    home.window?.performClose(nil)
    guard app.windows.isEmpty, NSApp.modalWindow == nil else { throw SyncFailure.invalid }

    // A modal alert runs its own event loop and suspends the task handling the first URL.
    let dismiss = Timer(timeInterval: 0.025, repeats: true) { timer in
        let closed = MainActor.assumeIsolated {
            guard NSApp.modalWindow != nil else { return false }
            NSApp.stopModal(withCode: .alertThirdButtonReturn)
            return true
        }
        if closed { timer.invalidate() }
    }
    RunLoop.main.add(dismiss, forMode: .modalPanel)
    defer { dismiss.invalidate() }
    let urls = [url, other.url, home.store.url]
    app.application(NSApp, open: urls)
    for _ in urls { await app.operation?.value }
    await app.catalogRefresh?.value
    guard !dismiss.isValid, app.operation == nil, app.windows.count == 2,
          let first = app.windows.first, first.store.id == other.id, first.window?.isVisible == true,
          let last = app.windows.last, last.store.id == home.store.id, last.window?.isVisible == true,
          last.currentID == home.currentID, last.editor?.string == home.editor?.string,
          last.editor?.isEditable == true else {
        throw WorkspaceIssue("잘못된 문서 링크의 오류 창을 닫은 뒤 나머지 패키지가 순서대로 열리지 않았습니다.")
    }
    first.window?.performClose(nil)
    guard app.windows.count == 1, app.windows.first === last else { throw SyncFailure.invalid }
    print("첫 링크의 오류 창을 닫은 뒤 나머지 두 워크스페이스를 차례로 열기 통과")
}
