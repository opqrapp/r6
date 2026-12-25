import AppKit

// Called only in a disposable app bundle with an isolated server and a random Keychain service.
@MainActor
func checkLoginWindow(session: AuthSession, documents: AuthDocumentController,
                      server: String, directory: URL) async throws {
    let token = UUID().uuidString
    let account = try SyncServerFixture.seed(directory: directory, token: token, account: "C")
    let api = AccountAPI(server: server, userID: account.userID, sessionToken: token)
    let saved = AccountCredentials(userID: api.userID, sessionToken: token, expiresAt: Date().addingTimeInterval(300))
    let keychain = AuthKeychain(server: server)
    let key = "r6.activeAccount." + server
    let application = WorkspaceApplication(session: session, documents: documents)
    try await keychain.save(SavedAccount(credentials: saved, profile: account))
    do {
        UserDefaults.standard.set(api.userID, forKey: key)
        session.showLogin()
        let first = try await waitForPersonalWindow()
        guard session.api == api, session.hasOpenEditors?() == true,
              first.store.name == "나의 워크스페이스", first.activeEntry?.name == "제목 없음",
              let documentID = first.currentID, let editor = first.editor, editor.string.isEmpty,
              first.window?.firstResponder === editor,
              let binding = try WorkspaceStore.connection(at: first.store.url),
              binding.account?.userID == account.userID,
              binding.account?.organizationID == account.personalOrganizationID else {
            throw WorkspaceIssue("로그인 후 개인 워크스페이스의 첫 문서에 입력할 준비가 되지 않았습니다.")
        }
        let text = "첫 문서에 바로 입력한 메모"
        editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        try first.saveCurrent()
        let remote = try await api.workspace(binding.workspace)
        guard remote.organizationID == account.personalOrganizationID,
              remote.published == WorktreeProfile.current?.isSync,
              try first.store.load(documentID).rows.first?.content.first?.text == text else {
            throw WorkspaceIssue("개인 워크스페이스의 등록 상태 또는 저장한 본문이 일치하지 않습니다.")
        }

        first.window?.performClose(nil)
        guard visibleWorkspaceWindows().isEmpty, application.applicationOpenUntitledFile(NSApp) else {
            throw WorkspaceIssue("편집 창을 닫은 뒤 개인 워크스페이스를 다시 열지 못했습니다.")
        }
        let restored = try await waitForPersonalWindow()
        guard restored.store.url == first.store.url, restored.store.id == first.store.id,
              try WorkspaceStore.connection(at: restored.store.url) == binding,
              restored.currentID == documentID, let reopened = restored.editor,
              reopened.string == text, restored.window?.firstResponder === reopened else {
            throw WorkspaceIssue("다시 연 창에서 같은 사본의 문서와 본문, 입력 위치를 복원하지 못했습니다.")
        }

        try await checkWorkspaceExplorer(application, first: restored)
        application.logout(nil)
        for _ in 0..<200 {
            try await Task.sleep(for: .milliseconds(25))
            if session.api == nil {
                do { _ = try await api.me() }
                catch AccountError.authentication { break }
            }
        }
        guard session.api == nil, session.hasOpenEditors?() == false, visibleWorkspaceWindows().isEmpty,
              UserDefaults.standard.string(forKey: key) == nil, try await keychain.read(api.userID) == nil
        else { throw WorkspaceIssue("로그아웃 뒤 편집 창 또는 계정 정보가 남아 있습니다.") }
        do {
            _ = try await api.me()
            throw SyncFailure.invalid
        } catch AccountError.authentication {}
    } catch {
        try? await keychain.remove(api.userID)
        throw error
    }
    print("로그인 후 개인 공간 자동 열기, 첫 문서 입력·저장·재열기와 로그아웃 통과")
}

@MainActor
private func visibleWorkspaceWindows() -> [WorkspaceWindow] {
    NSApp.windows.compactMap { $0.windowController as? WorkspaceWindow }.filter { $0.window?.isVisible == true }
}

@MainActor
private func waitForPersonalWindow() async throws -> WorkspaceWindow {
    for _ in 0..<200 {
        let visible = visibleWorkspaceWindows()
        guard visible.count <= 1 else { throw WorkspaceIssue("개인 워크스페이스가 여러 창에 열렸습니다.") }
        if let window = visible.first { return window }
        try await Task.sleep(for: .milliseconds(25))
    }
    throw WorkspaceIssue("개인 워크스페이스 편집 창이 자동으로 열리지 않았습니다.")
}
