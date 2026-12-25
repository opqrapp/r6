import AppKit

@MainActor
func checkWorkspaceApplication() throws {
    let files = FileManager.default
    let suite = "r6.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let root = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent(".build/" + suite)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let package = root.appendingPathComponent("com.opqrapp.r6.dev/나의 워크스페이스.r6workspace")
    let recentKey = "r6.recentWorkspaces"
    let legacy = root.appendingPathComponent("com.opqrapp.r6/나의 워크스페이스.r6workspace")
    try files.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: false)
    let previous = try WorkspaceStore(url: legacy, create: true)
    try checkAppChannels(previous)

    func launch() -> (WorkspaceApplication, WorkspaceWindow) {
        let delegate = WorkspaceApplication(defaults: defaults, applicationSupport: root)
        let opened = delegate.applicationOpenUntitledFile(NSApp)
        let windows = NSApp.windows.filter { $0.isVisible && $0.canBecomeMain }
        guard opened, windows.count == 1, let controller = windows.first?.windowController as? WorkspaceWindow else {
            preconditionFailure("시작 시 환영 창 없이 워크스페이스 창 하나만 열려야 함")
        }
        return (delegate, controller)
    }

    let other = try WorkspaceStore(url: root.appendingPathComponent("회의.r6workspace"), create: true)
    defer { clearNavigationHistory(other) }
    defaults.set([other.url.path], forKey: recentKey)
    let (_, recent) = launch()
    precondition(recent.store.id == other.id && !files.fileExists(atPath: package.path))
    precondition(recent.editor == nil && !recent.rail.contents.isEnabled)
    recent.window?.close()

    defaults.removeObject(forKey: recentKey)
    let (application, first) = launch()
    defer { clearNavigationHistory(first.store) }
    precondition(first.store.url.path == package.path && defaults.stringArray(forKey: recentKey) == [package.path])
    precondition(first.store.id != previous.id && files.fileExists(atPath: legacy.path))
    precondition(first.entries.count == 1 && first.activeEntry?.name == "제목 없음")
    let editor = first.editor!
    precondition(first.window?.firstResponder === editor)
    let here = NSRange(location: NSNotFound, length: 0)
    editor.insertText("첫 메", replacementRange: here)
    editor.setMarkedText("모", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    first.importing = true
    precondition(!application.prepareToQuit() && editor.hasMarkedText())
    first.importing = false
    precondition(application.prepareToQuit() && !editor.hasMarkedText())
    precondition(first.window?.isDocumentEdited == false)
    first.window?.performClose(nil)

    for clearHistory in [false, true] {
        if clearHistory { defaults.removeObject(forKey: recentKey) }
        let (_, restored) = launch()
        defer { restored.window?.close() }
        precondition(restored.store.id == first.store.id && restored.currentID == first.currentID)
        precondition(restored.entries.count == 1 && restored.editor?.string == "첫 메모")
        precondition(defaults.stringArray(forKey: recentKey) == [package.path])
    }
    print("워크스페이스 최근 기록 우선, 최초 생성, 입력 초점과 재실행 복원 통과")
}

@MainActor
private func checkAppChannels(_ store: WorkspaceStore) throws {
    precondition(AppChannel.current == .dev)
    let linked = "com.opqrapp.r6.dev." + UUID().uuidString
    precondition(WorktreeProfile.mode(for: linked) == .local)
    precondition(WorktreeProfile.mode(for: linked + ".sync") == .sync)
    for id in ["com.opqrapp.r6.dev.", "com.opqrapp.r6.dev.invalid", linked + ".sync.extra",
               "com.opqrapp.r6.prod." + UUID().uuidString] {
        precondition(WorktreeProfile.mode(for: id) == nil)
    }
    for id in [linked, linked + ".sync"] {
        let other = URL.applicationSupportDirectory.appending(path: id + "/Workspaces/원고.r6workspace")
        do {
            try WorktreeProfile.checkWorkspace(other)
            preconditionFailure("원본 앱에서 다른 워크트리의 자료에 접근할 수 없음")
        } catch is WorkspaceIssue {}
    }
    precondition(Set(AppChannel.allCases.map(\.bundleIdentifier)).count == 3)
    precondition(Set(AppChannel.allCases.map(\.name)).count == 3)
    for channel in AppChannel.allCases {
        for destination in AppChannel.allCases {
            precondition(channel.allows(server: destination.server) == (channel == destination))
        }
        precondition(channel.allows(server: "https://example.org/sync") == (channel == .dev))
        precondition(channel.requiresVMToken == (channel != .dev))
    }
    precondition(AppChannel.dev.allows(server: "http://localhost:8080"))
    for channel in [AppChannel.beta, .prod] {
        let variant = channel.server.uppercased() + ".:443/path"
        precondition(!AppChannel.dev.allows(server: variant))
        precondition(!channel.allows(server: channel.server + "/path"))
    }

    try store.enableSync(server: AppChannel.beta.server, workspace: store.id, publish: true)
    let pending = try store.pendingSync()
    do {
        _ = try WorkspaceApplication.leaseForEditing(store)
        preconditionFailure("베타 서버에 연결된 워크스페이스를 개발 앱에서 편집할 수 없음")
    } catch let error as WorkspaceIssue {
        precondition(error.localizedDescription.contains(AppChannel.beta.name))
    }
    let remaining = try store.pendingSync()
    precondition(remaining != nil && remaining == pending)
    _ = try WorkspaceLease(url: store.url)
    print("앱별 서버 제한과 다른 환경의 워크스페이스 편집 차단 통과")
}
