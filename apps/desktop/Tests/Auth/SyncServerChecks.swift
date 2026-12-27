import AppKit

@MainActor
func checkSyncServerSelection() throws {
    let suite = "r6.server." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suite) else { throw SyncFailure.invalid }
    defer { defaults.removePersistentDomain(forName: suite) }
    let updates = AppUpdates(defaults: defaults)
    precondition(!SyncServer.canChoose && SyncServer.current == nil)
    precondition(SyncServer.load(for: .prod, in: defaults) == .prod)
    defaults.set("https://example.org", forKey: "r6.syncServer")
    precondition(SyncServer.load(for: .prod, in: defaults) == .prod)
    for target in [SyncServer.beta, .prod] {
        let previous = updates.includesBeta
        try target.save(in: defaults)
        precondition(updates.includesBeta == previous)
        updates.includesBeta.toggle()
        precondition(SyncServer.load(for: .prod, in: defaults) == target)
        precondition(SyncServer.load(for: .beta, in: defaults) == .beta)
        precondition(SyncServer.load(for: .dev, in: defaults) == nil)
        precondition(!AppChannel.current.allows(server: target.address))
    }
    try checkIndependentServerCopies(suite)
    checkServerSwitchDrafts()
    print("서버 선택과 업데이트 구독의 독립성, 구형 베타와 개발 앱 격리, 서버별 사본 보존 통과")
}

@MainActor
private func checkServerSwitchDrafts() {
    let composer = CommentComposer()
    let drafts = CommentDrafts(composer: composer)
    let thread = CommentScreen.thread(UUID().uuidString)
    drafts.visit(workspace: UUID().uuidString, document: UUID().uuidString)
    drafts.show(thread)
    precondition(!drafts.hasUnsubmittedChanges)
    composer.input.string = "아직 보내지 않은 댓글"
    precondition(drafts.hasUnsubmittedChanges)
    drafts.show(.list)
    precondition(drafts.hasUnsubmittedChanges)
    drafts.show(thread)
    precondition(composer.input.string == "아직 보내지 않은 댓글")
    composer.input.string = ""
    precondition(!drafts.hasUnsubmittedChanges)
}

@MainActor
private func checkIndependentServerCopies(_ suite: String) throws {
    let support = FileManager.default.temporaryDirectory.appending(component: suite)
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: support) }
    let org = AccountOrganization(id: UUID().uuidString, name: "개인", role: "admin")
    let profile = AccountProfile(userID: UUID().uuidString, email: "test@example.invalid",
                                 personalOrganizationID: org.id, organizations: [org])
    func library(_ server: SyncServer) throws -> WorkspaceLibrary {
        let api = AccountAPI(server: server.address, userID: profile.userID, sessionToken: "test")
        return try WorkspaceLibrary(api: api, profile: profile, offline: true, applicationSupport: support)
    }

    // Even equal user and organization IDs must not share a registration queue across servers.
    for server in SyncServer.allCases {
        let space = try library(server)
        precondition(space.copies.isEmpty)
        let url = try space.destination("초안")
        let store = try WorkspaceStore(url: url, create: true)
        _ = try store.create(.document, name: server.title, parent: nil)
        try space.remember(WorkspaceCopy(name: "초안", path: url.path, localID: store.id, organizationID: org.id,
                                         requestID: UUID().uuidString))
    }
    for server in SyncServer.allCases {
        let copies = try library(server).copies
        guard copies.count == 1, let copy = copies.first,
              try WorkspaceStore(url: copy.url, create: false).entries().first?.name == server.title else {
            throw SyncFailure.invalid
        }
    }
}
