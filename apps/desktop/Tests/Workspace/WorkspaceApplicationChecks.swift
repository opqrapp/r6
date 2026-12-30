import AppKit

@MainActor
func checkWorkspaceApplication() throws {
    let files = FileManager.default
    let suite = "r6.tests." + UUID().uuidString
    let root = files.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let legacy = root.appendingPathComponent("com.opqrapp.r6/나의 워크스페이스.r6workspace")
    try files.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: false)
    let previous = try WorkspaceStore(url: legacy, create: true)
    try checkAppChannels(previous)
    try checkAppStorage(in: root)

    let api = AccountAPI(server: AppChannel.dev.server, userID: UUID().uuidString, sessionToken: "test")
    let old = try WorkspaceStore(url: root.appending(component: "기존.r6workspace"), create: true)
    _ = try old.create(.document, name: "이전 초안", parent: nil)
    let remoteID = UUID().uuidString
    try old.enableSync(server: api.server, workspace: remoteID, publish: true)
    let pending = try old.pendingSync()
    let org = UUID().uuidString
    let denied = AccountWorkspace(id: remoteID, organizationID: org, name: "개인", published: true,
                                  canMigrateLocalV2: false)
    do {
        try old.migrateAccount(api: api, workspace: denied)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    let allowed = AccountWorkspace(id: remoteID, organizationID: org, name: "개인", published: true,
                                   canMigrateLocalV2: true)
    try old.migrateAccount(api: api, workspace: allowed)
    guard let binding = try WorkspaceStore.connection(at: old.url),
          binding.account?.userID == api.userID, binding.account?.organizationID == org,
          try old.syncCursor() == 0, try old.pendingSync() == pending, pending != nil else {
        throw SyncFailure.invalid
    }
    let parent = root.appending(component: "사본 폴더")
    try files.createSymbolicLink(at: parent, withDestinationURL: old.url.deletingLastPathComponent())
    let copy = parent.appending(component: old.url.lastPathComponent)
    let profile = AccountProfile(userID: api.userID, email: "test@example.invalid", personalOrganizationID: org,
                                 organizations: [AccountOrganization(id: org, name: "개인", role: "admin")])
    let offline = try WorkspaceLibrary(api: api, profile: profile, offline: true, applicationSupport: root)
    try offline.remember(WorkspaceCopy(name: "초안", path: old.url.path, localID: old.id, organizationID: org,
                                       requestID: UUID().uuidString, remoteID: remoteID))
    guard try WorkspaceStore.connection(at: copy) == binding,
          try WorkspaceStore(url: copy, create: false).id == old.id, offline.displayName(for: copy) == "초안" else {
        throw WorkspaceIssue("같은 사본의 경로에 따라 계정 연결 정보가 다릅니다.")
    }
    let linked = root.appending(component: "사본 링크.r6workspace")
    try files.createSymbolicLink(at: linked, withDestinationURL: old.url)
    do {
        _ = try WorkspaceStore.connection(at: linked)
        throw SyncFailure.invalid
    } catch is WorkspaceIssue {}
    print("실제 상위 폴더로 사본의 연결 정보를 확인하고 패키지 링크는 거부")
    let other = AccountAPI(server: api.server, userID: UUID().uuidString, sessionToken: "other")
    do {
        _ = try SyncEndpoint(api: other, binding: binding)
        throw SyncFailure.invalid
    } catch SyncFailure.authentication {}
    do {
        try old.detachSync()
        throw SyncFailure.invalid
    } catch WorkspaceStoreError.conflict {}
    print("이전 계정 검증, 미전송 작업 보존과 다른 계정의 동기화 차단 통과")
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
    precondition(AppChannel.dev.name == "스페이서 Dev")
    precondition(AppChannel.beta.name == "스페이서 Beta")
    precondition(AppChannel.prod.name == "스페이서")
    for channel in AppChannel.allCases {
        for destination in AppChannel.allCases {
            precondition(channel.allows(server: destination.server) == (channel == destination))
        }
        precondition(!channel.allows(server: "https://example.org/sync"))
    }
    for invalid in ["http://127.0.0.1:0", "http://127.0.0.1:65536", "http://127.0.0.1:1234/path",
                    "http://user@127.0.0.1:1234", "http://127.0.0.1:1234?query"] {
        precondition(!AppChannel.dev.allows(server: invalid))
    }
    for channel in [AppChannel.beta, .prod] {
        let variant = channel.server.uppercased() + ".:443/path"
        precondition(!AppChannel.dev.allows(server: variant))
        precondition(!channel.allows(server: channel.server + "/path"))
        do {
            try store.enableSync(server: channel.server, workspace: store.id, publish: true)
            throw SyncFailure.invalid
        } catch is WorkspaceIssue {}
    }
    guard try store.syncBinding() == nil else { throw SyncFailure.invalid }
    try store.enableSync(server: AppChannel.dev.server, workspace: store.id, publish: true)
    let pending = try store.pendingSync()
    // Simulate a package connected by an older build. Never discard its pending changes.
    try store.db.run("UPDATE sync_state SET server=?", [AppChannel.beta.server])
    guard let binding = try WorkspaceStore.connection(at: store.url),
          !AppChannel.current.allows(server: binding.server) else { throw SyncFailure.invalid }
    let remaining = try store.pendingSync()
    precondition(remaining != nil && remaining == pending)
    _ = try WorkspaceLease(url: store.url)
    print("앱별 서버 제한과 다른 환경의 워크스페이스 편집 차단 통과")
}
