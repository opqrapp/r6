import AppKit

@MainActor
func checkWorktreeProfile() async throws {
    guard let profile = try WorktreeProfile.startup.get(), let id = Bundle.main.bundleIdentifier,
          let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] else { throw SyncFailure.invalid }
    let support = URL(filePath: home).appending(path: "Library/Application Support")
    let root = support.appending(component: id)
    precondition(profile.workspaceDirectory.path == root.appending(component: "Workspaces").path)
    precondition(profile.isSync == (CommandLine.arguments.last == "sync"))
    precondition(AppChannel.current == .dev && AppChannel.current.name == profile.name)
    defer {
        profile.server?.stop()
        UserDefaults.standard.removePersistentDomain(forName: id)
    }
    if CommandLine.arguments.contains("--restart") {
        try await checkPendingAfterRelaunch()
        return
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

    let delegate = WorkspaceApplication()
    precondition(UserDefaults.standard.stringArray(forKey: "r6.recentWorkspaces") == nil)
    guard delegate.applicationOpenUntitledFile(NSApp),
          let window = NSApp.windows.compactMap({ $0.windowController as? WorkspaceWindow }).first else {
        throw SyncFailure.invalid
    }
    let store = window.store
    precondition(store.url.deletingLastPathComponent().path == profile.workspaceDirectory.path)
    window.window?.close()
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
    try await checkWorktreeCredentials()

    if let server = profile.server {
        let endpoint = try SyncEndpoint(server: server.address, workspace: store.id, token: server.token)
        do {
            try await SyncDownload.save(endpoint, to: alias.appending(component: "서버판.r6workspace"))
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
        try SyncKeychain.connect(endpoint, to: store, publish: true)
        try await WorkspaceSync(store: store, endpoint: endpoint).synchronize()
        server.stop()
        precondition(!server.isRunning)
        do {
            _ = try endpoint.request("HEAD", "changes")
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
        _ = try store.create(.document, name: "종료 중 작성", parent: nil)
        guard try store.pendingSync() != nil else { throw SyncFailure.invalid }
    }
    print("\(profile.name) 전용 폴더·인증·서버 검사 통과")
}

@MainActor
private func checkPendingAfterRelaunch() async throws {
    let delegate = WorkspaceApplication()
    guard delegate.applicationOpenUntitledFile(NSApp),
          let window = NSApp.windows.compactMap({ $0.windowController as? WorkspaceWindow }).first,
          let server = WorktreeProfile.current?.server,
          window.syncUI.binding?.server == server.address else { throw SyncFailure.invalid }
    defer { window.window?.close() }
    for _ in 0..<240 {
        if try window.store.pendingSync() == nil { break }
        try await Task.sleep(for: .milliseconds(50))
    }
    guard try window.store.pendingSync() == nil, try window.store.syncCursor() == 2 else {
        throw WorkspaceIssue("실험 앱을 다시 연 뒤 전송 대기 중이던 편집이 반영되지 않았습니다.")
    }
    print("워크트리 앱 재실행 후 기존 서버에 미전송 변경 반영 통과")
}
