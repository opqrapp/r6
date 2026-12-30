import AppKit

// Called only in a disposable app bundle with an isolated server and a random Keychain service.
@MainActor
func checkLoginWindow(session: AuthSession, documents: AuthDocumentController,
                      server: String, directory: URL, peer: WorkspaceLibrary) async throws {
    let token = UUID().uuidString
    let account = try SyncServerFixture.seed(directory: directory, token: token, account: "C")
    let api = AccountAPI(server: server, userID: account.userID, sessionToken: token)
    let google = GoogleProfile(name: "이하늘", picture: nil)
    let saved = AccountCredentials(userID: api.userID, sessionToken: token,
                                   expiresAt: Date().addingTimeInterval(300), googleProfile: google)
    let keychain = AuthKeychain(server: server)
    let key = "r6.activeAccount." + server
    let application = WorkspaceApplication(session: session, documents: documents)
    try await keychain.save(SavedAccount(credentials: saved, profile: account))
    do {
        UserDefaults.standard.set(api.userID, forKey: key)
        session.showLogin()
        let first = try await waitForPersonalWindow()
        guard session.api == api, session.api?.googleProfile == google, session.hasOpenEditors?() == true,
              first.detail.account.badge?.name == "이하늘", first.detail.account.badge?.initial == "이",
              first.detail.account.photo == nil,
              first.store.name == "개인 작업공간", first.activeEntry?.name == "첫 노트",
              first.space.draftEntries.isEmpty, let folder = first.entries.first(where: { $0.name == "노트" }),
              folder.kind == .folder, folder.parent == nil, first.activeEntry?.parent == folder.id,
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

        let caret = NSRange(location: "첫 문서에".utf16.count, length: 0)
        editor.setSelectedRange(caret)
        first.window?.performClose(nil)
        guard visibleWorkspaceWindows().isEmpty, application.applicationOpenUntitledFile(NSApp) else {
            throw WorkspaceIssue("편집 창을 닫은 뒤 개인 워크스페이스를 다시 열지 못했습니다.")
        }
        let restored = try await waitForPersonalWindow()
        guard restored.store.url == first.store.url, restored.store.id == first.store.id,
              restored.space.draftEntries.isEmpty, restored.activeEntry?.parent == folder.id,
              try WorkspaceStore.connection(at: restored.store.url) == binding,
              restored.currentID == documentID, let reopened = restored.editor,
              reopened.string == text, reopened.selectedRange() == caret, restored.window?.firstResponder === reopened else {
            throw WorkspaceIssue("다시 연 창에서 같은 사본의 문서와 본문, 입력 위치를 복원하지 못했습니다.")
        }

        try await checkWorkspaceExplorer(application, first: restored)
        try await checkOrganizationSidebar(application, owner: restored, peer: peer)
        guard session.api?.googleProfile == google,
              try await keychain.read(api.userID)?.credentials.googleProfile == google else {
            throw WorkspaceIssue("조직 목록을 새로 고친 뒤 Google 프로필이 사라졌습니다.")
        }
        try await checkWindowRequests(application)
        if WorktreeProfile.current?.isSync == true {
            try await checkCancelledLogout(application, documents: documents)
            try await checkDocumentLinkWithComparison(application)
        }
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
private func checkCancelledLogout(_ app: WorkspaceApplication, documents: AuthDocumentController) async throws {
    await app.operation?.value
    guard let library = app.current else { throw SyncFailure.invalid }
    let draft = OutlineDocument()
    draft.fileType = "com.opqrapp.r6.outline"
    documents.addDocument(draft)
    draft.makeWindowControllers()
    draft.showWindows()
    defer { draft.close() }
    draft.updateChangeCount(.changeDone)
    guard let window = draft.windowControllers.first?.window else { throw SyncFailure.invalid }

    // An in-flight membership change must still be able to finish while AppKit asks about a draft.
    let gate = AsyncStream<Void>.makeStream()
    defer { gate.continuation.finish() }
    var completed = false
    app.runOperation { source in
        for await _ in gate.stream {}
        try app.requireCurrent(source)
        completed = true
    }
    guard let operation = app.operation else { throw SyncFailure.invalid }
    app.logout(nil)
    try await eventuallyShared("로그아웃 중 문서 저장 확인") { window.attachedSheet?.isVisible == true }
    guard let save = window.attachedSheet as? NSSavePanel else { throw SyncFailure.invalid }
    let active = app.current === library
    gate.continuation.finish()
    await operation.value
    save.cancel(nil)
    try await eventuallyShared("로그아웃 취소") { window.attachedSheet == nil }
    guard active, completed, app.current === library, draft.isDocumentEdited else {
        throw WorkspaceIssue("로그아웃을 취소했지만 조직 변경 처리나 계정 연결이 끊겼습니다.")
    }
    print("저장하지 않은 문서의 로그아웃 취소와 진행 중인 조직 작업 유지 통과")
}

@MainActor
func checkLocalLogin(session: AuthSession, documents: AuthDocumentController, restart: Bool) async throws {
    let key = "r6.activeAccount." + AppChannel.current.server
    precondition(UserDefaults.standard.object(forKey: key) == nil)
    let application = WorkspaceApplication(session: session, documents: documents)
    session.showLogin()
    _ = application.applicationOpenUntitledFile(NSApp)
    guard !NSApp.windows.contains(where: { $0.isVisible && $0.delegate is AuthLoginWindow }) else {
        throw WorkspaceIssue("로컬 앱을 시작할 때 Google 로그인 창이 나타났습니다.")
    }

    let window = try await waitForPersonalWindow()
    guard application.windows.count == 1, let profile = session.profile, session.api?.googleProfile == nil,
          let binding = try WorkspaceStore.connection(at: window.store.url),
          binding.account?.localOnly == true, binding.account?.userID == profile.userID,
          binding.account?.organizationID == profile.personalOrganizationID,
          let editor = window.editor, window.window?.firstResponder === editor,
          UserDefaults.standard.object(forKey: key) == nil else {
        throw WorkspaceIssue("로컬 세션에서 개인 워크스페이스를 편집할 준비가 되지 않았습니다.")
    }
    let text = "로컬 사본 " + window.store.id
    if restart {
        guard editor.string == text else {
            throw WorkspaceIssue("로컬 앱을 다시 열었을 때 같은 사본의 메모가 복원되지 않았습니다.")
        }
        print("Google 로그인 없이 로컬 개인 공간 열기, 입력·저장·재실행 통과")
    } else {
        guard editor.string.isEmpty else { throw SyncFailure.invalid }
        editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        try window.saveCurrent()
        try await checkOrganizationSidebar(application, owner: window)
    }
    window.window?.performClose(nil)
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
