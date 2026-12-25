import AppKit

// Run once in each test bundle so the real app identity selects the credential policy.
@MainActor
func checkWorktreeCredentials() async throws {
    guard let profile = WorktreeProfile.current else { throw SyncFailure.invalid }
    let directory = profile.workspaceDirectory.appending(component: UUID().uuidString)
    let files = FileManager.default
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let first = try WorkspaceStore(url: directory.appending(component: "원본.r6workspace"), create: true)
    let document = try first.create(.document, name: "회의록", parent: nil)
    let local = WorkspaceWindow(store: first)
    try local.start()
    precondition(local.window?.title.contains(profile.name) == true)
    precondition(local.syncUI.button.isEnabled == profile.isSync && local.syncUI.binding == nil)
    local.window?.close()

    precondition(!WorkkitSync.isAvailable)
    let foreign = SyncBinding(server: "https://example.invalid", workspace: first.id)
    let blocked = SyncKeychain(store: first, binding: foreign)
    guard try blocked.read() == nil else { throw SyncFailure.authentication }
    let replacement = try SyncCredentials(token: UUID().uuidString)
    do {
        try blocked.replace(replacement) { preconditionFailure("외부 서버의 인증 정보를 저장할 수 없음") }
        throw SyncFailure.invalid
    } catch SyncFailure.authentication {}
    guard profile.isSync else {
        precondition(profile.credentials == nil && local.syncUI.button.title == "로컬 전용")
        return
    }

    guard let active = profile.credentials else { throw SyncFailure.authentication }
    let endpoint = try SyncEndpoint(server: AppChannel.current.server, workspace: first.id, token: active.token)
    let key = SyncKeychain(store: first, binding: endpoint.binding)
    try SyncKeychain.connect(endpoint, to: first, publish: true)
    do {
        try key.replace(replacement) { preconditionFailure("전용 서버의 인증 정보를 교체할 수 없음") }
        throw SyncFailure.invalid
    } catch SyncFailure.authentication {}
    try key.remove()
    guard try key.read() == active else { throw SyncFailure.authentication }

    let sender = WorkspaceSync(store: first, endpoint: endpoint)
    try await sender.synchronize()
    let copyURL = directory.appending(component: "사본.r6workspace")
    try await SyncDownload.save(endpoint, to: copyURL)
    let copy = try WorkspaceStore(url: copyURL, create: false)
    guard copy.id != first.id, try copy.syncBinding() == endpoint.binding else { throw SyncFailure.invalid }
    try await checkWorktreeResume(copy, sender: sender, document: document.id)
    try key.replace(nil) { try first.detachSync() }
    guard try first.syncBinding() == nil, try key.read() == active else { throw SyncFailure.invalid }
}

@MainActor
private func checkWorktreeResume(_ copy: WorkspaceStore, sender: WorkspaceSync, document: String) async throws {
    let initial = WorkspaceWindow(store: copy)
    try initial.start()
    initial.syncUI.pause()
    initial.window?.close()
    for (paused, name) in [(true, "일시 정지 후 재개"), (false, "창을 다시 열어 자동 연결")] {
        try sender.store.update(document, name: name, parent: nil)
        try await sender.synchronize()
        let window = WorkspaceWindow(store: copy)
        defer { window.window?.close() }
        try window.start()
        precondition(window.syncUI.paused == paused && window.activeEntry?.name != name)
        if paused { window.syncUI.retry() }
        for _ in 0..<240 {
            if window.activeEntry?.name == name { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard window.activeEntry?.name == name, try copy.syncCursor() == sender.store.syncCursor() else {
            throw WorkspaceIssue("워크트리 전용 서버 재연결 후 창이 갱신되지 않았습니다.")
        }
    }
}
