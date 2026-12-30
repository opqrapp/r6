import Foundation

@MainActor
final class DesktopService {
    static let shared = DesktopService()
    enum Phase: String { case idle, opening, ready, failed, locked }

    private let login = DesktopLogin()
    var loginPrompt: DesktopLogin.Prompt? { login.prompt }
    var canChangeLoginServer: Bool {
        phase == .failed && api == nil && documents.isEmpty && session?.changingAccount == false
            && loginPrompt?.busy == false
    }
    private var session: AuthSession?
    private var opening: Task<Void, Never>?
    private(set) var phase = Phase.idle
    private(set) var message = ""
    private(set) var library: WorkspaceLibrary?
    private(set) var opened: OpenWorkspace?
    private(set) var sync: WorkspaceSync?
    private(set) var status: SyncStatus?
    private(set) var paused = false
    let portrait = DesktopPortrait()
    let presence = DesktopPresence()
    let finding = DesktopFind()
    let sidebarSpaces = DesktopSpaces()
    var fileClipboard: DesktopClipboard?
    let shortcuts = DesktopShortcuts()
    let draftClose = DesktopDraftClose()
    var grants = [UInt64: DesktopGrant]()
    var autosave: DesktopAutosave?
    var changed = false
    var result = Data()
    var discussions = DesktopDiscussions()
    var transfer = DesktopTransfer()
    var organizationPanel: OrganizationPanel?
    var publicationDraft: PublicationDraft?
    private(set) var privateSpace: DesktopPrivateTabs?
    var tabs = TabStore()
    var background = [String: BackgroundSpace]()
    private var nextID: UInt64 = 1
    #if !R6_RELEASE
    private(set) var exampleHost: FindExampleHost?
    #endif
    #if R6_BLOOD_TESTS
    var fixture: WorkspaceStore?
    #endif

    var api: AccountAPI? { session?.api }

    func issueID() -> UInt64 {
        precondition(nextID != .max)
        defer { nextID += 1 }
        return nextID
    }

    func number(_ uuid: String) -> UInt64 {
        if let previous = tabs.identifiers[uuid] { return previous }
        let id = issueID()
        tabs.identifiers[uuid] = id
        tabs.keys[id] = uuid
        return id
    }

    func privateDocument(_ id: UInt64) -> Bool {
        guard let key = tabs.keys[id] else { return false }
        return activePrivateIDs.contains(key)
    }

    func entry(_ id: UInt64) throws -> WorkspaceEntry {
        guard let key = tabs.keys[id], let entry = try requireStore().explorerEntries().first(where: { $0.id == key })
        else { throw WorkspaceStoreError.invalidEntry }
        return entry
    }

    func requireStore(write: Bool = false, organize: Bool = false) throws -> WorkspaceStore {
        #if !R6_RELEASE
        if FindExampleHost.requested {
            guard phase == .ready, let exampleHost, library == nil, opened == nil, session == nil else {
                throw WorkspaceStoreError.invalidEntry
            }
            return exampleHost.example.store
        }
        #endif
        #if R6_BLOOD_TESTS
        if let fixture { return fixture }
        #endif
        guard phase == .ready, let library, let opened, api == library.api else {
            throw WorkspaceIssue(message.isEmpty ? "로그인이 필요합니다." : message)
        }
        let access = library.access(for: opened.binding, at: opened.store.url)
        guard (!write || access?.canEdit != false), (!organize || access?.canOrganize != false)
        else { throw AccountError.rejected(403) }
        return opened.store
    }

    func start() throws {
        #if !R6_RELEASE
        if FindExampleHost.requested {
            if exampleHost != nil { return }
            guard FindExampleHost.available, let profile = try WorktreeProfile.startup.get(),
                  !profile.isSync, profile.server == nil else { throw WorkspaceStoreError.invalidEntry }
            let host = try FindExampleHost(directory: profile.workspaceDirectory)
            exampleHost = host
            selected = number(host.example.homeID)
            bindDiscussions(to: host.example.store)
            phase = .ready
            return
        }
        #endif
        #if R6_BLOOD_TESTS
        if fixture != nil { phase = .ready; return }
        #endif
        guard phase == .idle else { return }
        _ = try WorktreeProfile.startup.get()
        let auth = AuthSession { [login] in login }
        session = auth
        login.report = { [weak self] text, busy in
            guard let self else { return }
            message = text
            if phase != .locked || busy { phase = busy ? .opening : .failed }
        }
        auth.hasOpenEditors = { [weak self] in self?.documents.isEmpty == false }
        auth.onLogin = { [weak self] in self?.openDefault() }
        auth.onLock = { [weak self] in self?.lock() }
        auth.onCancel = { [weak self] in self?.phase = .failed }
        phase = .opening
        auth.showLogin()
    }

    private func openDefault() {
        guard let api, let profile = session?.profile else { return }
        phase = .opening
        message = "워크스페이스를 여는 중입니다."
        opening = Task { [weak self] in
            guard let self else { return }
            do {
                let source = try WorkspaceLibrary(api: api, profile: profile, offline: session?.isOffline == true)
                let workspace = try await source.openDefault()
                try Task.checkCancellation()
                try activate(workspace, in: source)
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed
                message = error.localizedDescription
            }
        }
    }

    func activate(_ space: OpenWorkspace, in source: WorkspaceLibrary) throws {
        guard api == source.api, space.binding.account?.userID == source.api.userID,
              space.binding.server == source.api.server, try WorkspaceStore.readBinding(space.store.db) == space.binding
        else { throw AccountError.authentication }
        let endpoint = try space.store.syncBinding().map {
            try SyncEndpoint(api: source.api, binding: $0, accessChecks: source.workspaceChecks)
        }
        stopPresence()
        grants.removeAll()
        transfer = DesktopTransfer()
        organizationPanel = nil
        publicationDraft = nil
        finding.reset()
        sidebarSpaces.reset(keepingIDs: library === source)
        if library !== source { fileClipboard = nil }
        if !changeTabs(to: space, in: source) {
            sync?.stop()
            privateSpace?.privateSync.stop()
        }
        privateSpace = nil
        sync = nil
        status = nil
        library = source
        portrait.update(source, service: self)
        opened = space
        bindDiscussions(to: space.store)
        discussions.comments.setCanPost(source.access(for: space.binding, at: space.store.url)?.canEdit != false)
        changed = true
        phase = .ready
        message = ""
        source.onMembershipLoss = { [weak self, weak source] ids in
            guard let self, library === source, let opened else { return }
            sidebarSpaces.reset()
            changed = true
            guard ids.contains(opened.binding.workspace) || background.values.contains(where: { ids.contains($0.workspace.binding.workspace) }) else { return }
            lock()
        }
        source.onAccessChange = { [weak self, weak source] id, grant in
            guard let self, library === source else { return }
            sidebarSpaces.reset()
            changed = true
            for cached in background.values where cached.workspace.binding.workspace == id {
                cached.worker?.canPush = grant.canEdit
                cached.comments?.comments.setCanPost(grant.canEdit)
            }
            guard opened?.binding.workspace == id else { return }
            sync?.canPush = grant.canEdit
            discussions.comments.setCanPost(grant.canEdit)
        }
        paused = endpoint != nil && UserDefaults.standard.bool(forKey: pauseKey(space))
        if let endpoint, !paused { run(endpoint, space: space) }
    }

    private func pauseKey(_ space: OpenWorkspace) -> String {
        SyncLocation(store: space.store, binding: space.binding).pauseKey
    }

    private func run(_ endpoint: SyncEndpoint, space: OpenWorkspace) {
        let worker = WorkspaceSync(store: space.store, endpoint: endpoint)
        worker.canPush = library?.access(for: space.binding, at: space.store.url)?.canEdit != false
        sync = worker
        worker.onStatus = { [weak self, weak worker] state in
            guard let self, sync === worker else { return }
            status = state
        }
        worker.canApply = { [weak self, weak worker] targets in
            guard let self, sync === worker, api != nil else { return false }
            return editing.isDisjoint(with: targets)
        }
        worker.onApplied = { [weak self, weak worker] _, _ in
            guard let self, sync === worker else { return }
            changed = true
        }
        worker.onAccessFailure = { [weak self, weak worker] failure in
            guard let self, sync === worker, let api else { return }
            if case .authentication = failure { session?.expire(api) }
            else { lock() }
        }
        let drafts = DesktopPrivateTabs(store: space.store, service: self)
        privateSpace = drafts
        drafts.privateSync.start(endpoint: endpoint)
        worker.start()
        discussions.comments.setCanPost(worker.canPush)
        discussions.comments.start(endpoint) { [weak worker] failure in worker?.onAccessFailure?(failure) }
    }

    func syncCommand(retry: Bool) throws {
        if retry && (phase == .failed || phase == .locked) {
            if api != nil { openDefault() }
            else { phase = .opening; login.action?() }
            return
        }
        let store = try requireStore()
        guard let opened, let library, let binding = try store.syncBinding() else {
            throw WorkspaceIssue("이 워크스페이스는 이 Mac에만 저장됩니다.")
        }
        discussions.stop()
        privateSpace?.privateSync.stop()
        privateSpace = nil
        stopPresence()
        if !retry, !paused {
            sync?.stop()
            sync = nil
            status = nil
            paused = true
            UserDefaults.standard.set(true, forKey: pauseKey(opened))
        } else {
            let endpoint = try SyncEndpoint(api: library.api, binding: binding, accessChecks: library.workspaceChecks)
            sync?.stop()
            UserDefaults.standard.removeObject(forKey: pauseKey(opened))
            paused = false
            run(endpoint, space: opened)
        }
    }

    func updateOpenDocuments(_ ids: [UInt64]) throws {
        let entries = try requireStore().explorerEntries()
        retainTabs(ids)
        let valid = Set(entries.lazy.filter { $0.kind == .document }.map(\.id))
        let open = Set(ids.compactMap { tabs.keys[$0] }).intersection(valid)
        documents = documents.filter { open.contains($0.key) }
        let next = entries.filter { $0.isPrivateEntry && open.contains($0.id) }.map(\.id).sorted()
        guard next != activePrivateIDs else { return }
        tabs.privateIDs = next
        privateSpace?.privateSync.wake()
    }

    func updateEditing(_ ids: [UInt64]) {
        for cached in background.values {
            cached.tabs.editing = Set(ids.compactMap { cached.tabs.keys[$0] })
        }
        let next = Set(ids.compactMap { tabs.keys[$0] })
        let released = editing.subtracting(next)
        tabs.editing = next
        guard !released.isEmpty else { return }
        if !released.isDisjoint(with: activePrivateIDs) { privateSpace?.privateSync.wake() }
        sync?.wake()
    }

    func backgroundAccessFailure(_ failure: SyncFailure) {
        if case .authentication = failure, let api { session?.expire(api) }
        else { lock() }
    }

    private func lock() {
        portrait.clear()
        for cached in background.values { cached.stop() }
        stopPresence()
        grants.removeAll()
        cancelPanels()
        opening?.cancel()
        opening = nil
        sync?.stop()
        privateSpace?.privateSync.stop()
        privateSpace = nil
        sync = nil
        discussions.stop()
        discussions = DesktopDiscussions()
        transfer = DesktopTransfer()
        organizationPanel = nil
        publicationDraft = nil
        finding.reset()
        sidebarSpaces.reset()
        fileClipboard = nil
        library = nil
        opened = nil
        result.removeAll()
        phase = .locked
        message = "워크스페이스 접근 권한을 다시 확인해 주세요."
    }

    func logout() throws {
        guard phase == .ready, let session, library != nil, Standalone.openFiles.isEmpty else {
            throw WorkspaceIssue("개요 파일 창을 닫은 후 로그아웃할 수 있습니다.")
        }
        lock()
        releaseTabs()
        phase = .opening
        session.logout()
    }

    func cancelLogin() {
        guard let prompt = login.prompt, prompt.busy && prompt.cancellable else { return }
        login.cancel?()
    }

    func stop() {
        lock()
        releaseTabs()
        #if !R6_RELEASE
        exampleHost = nil
        #endif
        session?.prepareForRestart()
        session = nil
        login.report = nil
        phase = .idle
        #if R6_BLOOD_TESTS
        if let fixture {
            let suite = "r6.desktop-tests." + fixture.id
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            self.fixture = nil
            try? FileManager.default.removeItem(at: fixture.url.deletingLastPathComponent())
            return
        }
        #endif
        if let profile = try? WorktreeProfile.startup.get() { profile.server?.stop() }
    }
}
