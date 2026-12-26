import AppKit

@MainActor
func checkWorktreeProfile(session: AuthSession, documents: AuthDocumentController) async throws {
    guard let profile = try WorktreeProfile.startup.get(), let id = Bundle.main.bundleIdentifier,
          let server = profile.server,
          let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] else { throw SyncFailure.invalid }
    let support = URL(filePath: home).appending(path: "Library/Application Support")
    let root = support.appending(component: id)
    precondition(profile.workspaceDirectory.path == root.appending(component: "Workspaces").path)
    precondition(profile.isSync == (CommandLine.arguments.last == "sync"))
    precondition(AppChannel.current == .dev && AppChannel.current.name == profile.name)
    defer {
        server.stop()
        UserDefaults.standard.removePersistentDomain(forName: id)
    }
    let restart = CommandLine.arguments.contains("--restart")
    if !profile.isSync && (restart || CommandLine.arguments.contains("--local-login")) {
        try await checkLocalLogin(session: session, documents: documents, restart: restart)
        return
    }

    let token = UUID().uuidString
    let account = try SyncServerFixture.seed(directory: root.appending(component: "Server"), token: token)
    let api = AccountAPI(server: server.address, userID: account.userID, sessionToken: token)
    let library = try WorkspaceLibrary(api: api, profile: account, offline: false)
    try await library.refresh()
    if restart {
        guard let copy = library.copies.first else { throw SyncFailure.invalid }
        let opened = try await library.resume(copy)
        let endpoint = try SyncEndpoint(api: api, binding: opened.binding)
        guard try opened.store.pendingSync() != nil else { throw SyncFailure.invalid }
        try await WorkspaceSync(store: opened.store, endpoint: endpoint).synchronize()
        guard try opened.store.pendingSync() == nil, try opened.store.syncCursor() == 2 else {
            throw WorkspaceIssue("실험 앱을 다시 연 뒤 전송 대기 중이던 편집이 반영되지 않았습니다.")
        }
        print("워크트리 앱 재실행 후 기존 서버에 미전송 변경 반영 통과")
        return
    }

    if CommandLine.arguments.contains("--sync-keychain") {
        try await checkLoginWindow(session: session, documents: documents, server: server.address,
                                   directory: root.appending(component: "Server"), peer: library)
    }

    let files = FileManager.default
    let outside = root.appending(component: "Workspaces-other")
    try files.createDirectory(at: outside, withIntermediateDirectories: false)
    let alias = profile.workspaceDirectory.appending(component: "외부 링크")
    try files.createSymbolicLink(at: alias, withDestinationURL: outside)
    for directory in [outside, alias, support] {
        let url = directory.appending(component: "외부.r6workspace")
        do {
            _ = try WorkspaceStore(url: url, create: true)
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
        precondition(!files.fileExists(atPath: url.path))
    }

    let store = try WorkspaceStore(url: profile.workspaceDirectory.appending(component: "기존.r6workspace"), create: true)
    for address in ["http://127.0.0.1:8787", "https://example.org", AppChannel.beta.server, AppChannel.prod.server] {
        precondition(!AppChannel.current.allows(server: address))
        do {
            try store.enableSync(server: address, workspace: store.id, publish: true)
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
        do {
            _ = try SyncEndpoint(server: address, workspace: store.id, token: "test")
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
    }
    guard try store.syncBinding() == nil else { throw SyncFailure.invalid }
    try await checkWorktreeCredentials(library: library, directory: root.appending(component: "Server"))
    try await checkOrganizationManagement(owner: library, directory: root.appending(component: "Server"))
    if profile.isSync {
        try await checkCollaboration(library: library, directory: root.appending(component: "Server"))
    }

    let original = try store.create(.document, name: "원본", parent: nil)
    let imported = try await library.create(name: "기존 자료 가져오기", organizationID: account.personalOrganizationID,
                                            source: store.url)
    guard try WorkspaceStore.connection(at: store.url) == nil,
          imported.store.id != store.id, imported.store.url != store.url,
          try imported.store.entries().first?.id == original.id,
          try store.entries().first?.id == original.id else { throw SyncFailure.invalid }
    print("기존 로컬 파일을 보존하고 새 조직 사본으로 가져오기 통과")

    let opened = try await library.create(name: "재시작 확인", organizationID: account.personalOrganizationID)
    if profile.isSync {
        let endpoint = try SyncEndpoint(api: api, binding: opened.binding)
        do {
            try await SyncDownload.save(endpoint, to: alias.appending(component: "서버판.r6workspace"))
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
        try await WorkspaceSync(store: opened.store, endpoint: endpoint).synchronize()
        server.stop()
        precondition(!server.isRunning)
        do {
            _ = try endpoint.request("HEAD", "changes")
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
        _ = try opened.store.create(.document, name: "종료 중 작성", parent: nil)
        guard try opened.store.pendingSync() != nil else { throw SyncFailure.invalid }
    }
    print("\(profile.name) 전용 폴더·인증·서버 검사 통과")
}
