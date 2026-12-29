import Foundation

enum PrivateTabSyncError: LocalizedError {
    case confirmationRequired, changed, unavailable

    var errorDescription: String? {
        switch self {
        case .confirmationRequired: "다른 기기에서도 닫힙니다. 동기화되지 않은 기기는 연결될 때 닫힙니다."
        case .changed: "다른 기기에서 문서가 바뀌었습니다. 내용을 확인한 뒤 다시 시도하세요."
        case .unavailable: "서버에 연결한 뒤 다시 시도하세요. 입력한 내용은 이 Mac에 남습니다."
        }
    }
}

/// The regular workspace log, asset service and collaboration channels never carry these rows.
@MainActor
final class PrivateTabSync {
    private weak var owner: PaneWorkspace?
    private var endpoint: SyncEndpoint?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var sleeping = false
    private var requested = false
    private var supportsFolders = true
    private var active = Set<String>()
    private var commands = Set<String>()
    private var oversized: [String: Int64] = [:]
    private var lastNotice: String?

    init(space: PaneWorkspace) { owner = space }

    func start(endpoint: SyncEndpoint) {
        stop()
        self.endpoint = endpoint
        wake()
    }

    func stop() {
        task?.cancel()
        task = nil
        generation = UUID()
        supportsFolders = true
        endpoint = nil
        requested = false
        sleeping = false
        oversized.removeAll()
        report(nil)
    }

    func wake() {
        guard endpoint != nil, owner != nil else { return }
        if task != nil && !sleeping {
            requested = true
            return
        }
        task?.cancel()
        schedule(after: .zero)
    }

    // Capture before detach. Once stop() cancels the poll, let its request settle before
    // rereading the ledger. A switch must not start a second poll or pull unrelated drafts.
    func pendingUpload() throws -> (@MainActor () async throws -> Void)? {
        guard let space = owner, let endpoint, let store = try space.store.existingPrivateTabStore() else { return nil }
        guard try store.draftFolder()?.pending == true
                || store.privateTabVersions().values.contains(where: \.pendingClose)
                || !store.pendingSavedDocuments().isEmpty else { return nil }
        return { [self, task] in
            await task?.value
            try Task.checkCancellation()
            guard self.endpoint == nil, active.isEmpty, commands.isEmpty else { throw SyncFailure.busy }
            let transfer = try replica(space, endpoint)
            for (id, version) in try transfer.store.privateTabVersions() where version.pendingClose {
                try transfer.check()
                try await transfer.flush(id, version: version)
            }
            try transfer.check()
            if try transfer.store.draftFolder()?.pending == true {
                _ = try await refreshIndex(transfer, space: space)
            }
            for item in try transfer.store.pendingSavedDocuments() {
                try transfer.check()
                _ = try await transfer.push(item.id, local: item.revision)
            }
        }
    }

    // The folder transaction runs without suspension on the same actor as transfers.
    func requireIdle(_ ids: Set<String>) throws {
        guard active.isDisjoint(with: ids), commands.isDisjoint(with: ids) else { throw SyncFailure.busy }
    }

    private func schedule(after delay: Duration) {
        sleeping = delay > .zero
        task = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let self, owner != nil else { return }
            sleeping = false
            requested = false
            var next = Duration.seconds(owner?.privateEntries.isEmpty == true ? 20 : 8)
            do {
                try await synchronize()
                report(nil)
            } catch {
                if Task.isCancelled { return }
                if case SyncFailure.rejected(404) = error { next = .seconds(60) }
                report(notice(for: error))
            }
            guard !Task.isCancelled, endpoint != nil else { return }
            schedule(after: requested ? .milliseconds(200) : next)
        }
    }

    private func notice(for error: Error) -> String? {
        switch error {
        case SyncFailure.size:
            return "개인 탭 동기화 보류 · 본문과 첨부의 전송 용량이 64 MiB를 넘었습니다."
        case is URLError, SyncFailure.temporary, SyncFailure.rejected(404):
            guard owner?.privateEntries.isEmpty == false else { return nil }
            return "개인 탭 동기화 대기 · 이 Mac에 보관하고 다시 연결합니다."
        default:
            return "개인 탭 동기화 보류 · " + error.localizedDescription
        }
    }

    private func report(_ message: String?) {
        guard message != lastNotice, let space = owner else { return }
        for host in space.selectedWindows {
            guard let window = host.window, window.subtitle.isEmpty || window.subtitle == lastNotice else { continue }
            window.subtitle = message ?? ""
        }
        lastNotice = message
    }

    private func openIDs(_ space: PaneWorkspace) -> [String] {
        var ids = Set<String>()
        for window in space.windows {
            for group in window.paneLayout.groups {
                for tab in group.tabs where tab.id != group.previewTabID && tab.id != window.finding.tabs?.temporary {
                    guard let item = window.panes.contents[tab.id], item.space === space,
                          item.session.isPrivateTab else { continue }
                    ids.insert(item.session.id)
                }
            }
        }
        return ids.sorted()
    }

    func synchronize() async throws {
        guard let space = owner, let endpoint else { throw PrivateTabSyncError.unavailable }
        let transfer = try replica(space, endpoint)
        let list = try await refreshIndex(transfer, space: space)
        try transfer.check()
        let heads = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        let entries = try transfer.store.entries()
        let local = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.revision) })
        let versions = try transfer.store.privateTabVersions()
        let ids = Set(local.keys).union(heads.keys).union(versions.keys)
        oversized = oversized.filter { id, revision in
            local[id] == revision && versions[id]?.remote == heads[id]?.revision && heads[id]?.sealed != true
        }
        var failure: Error?
        for id in ids.sorted() where oversized[id] == nil {
            if let version = versions[id], let head = heads[id], version.local == local[id],
               version.remote == head.revision, !version.pendingClose, !head.sealedByMe,
               space.byID[id] == nil { continue }
            try transfer.check()
            guard !commands.contains(id), active.insert(id).inserted else { continue }
            defer { active.remove(id) }
            do { try await transfer.reconcile(id, head: heads[id]) }
            catch SyncFailure.busy { continue }
            catch SyncFailure.size {
                oversized[id] = local[id]
                failure = SyncFailure.size
            }
            catch let error as URLError { throw error }
            catch { failure = error }
        }
        if let failure { throw failure }
        if !oversized.isEmpty { throw SyncFailure.size }
    }

    private func refreshIndex(_ transfer: PrivateTabTransfer, space: PaneWorkspace) async throws -> [PrivateTabHead] {
        let open = openIDs(space)
        let current = try transfer.store.draftFolder()
        let update = supportsFolders && current?.pending == true ? current : nil
        let index: SyncEndpoint.ListedTabs
        do {
            index = try await transfer.endpoint.privateTabListing(clientID: transfer.client, open: open, folder: update)
        } catch SyncFailure.rejected(400) where update != nil {
            // An older server rejects unknown request fields. Keep the pending folder and sync documents.
            try transfer.check()
            supportsFolders = false
            return try await transfer.endpoint.privateTabIndex(clientID: transfer.client, open: open)
        }
        try transfer.check()
        if let current, let remote = index.folder, remote.revision > current.revision,
           try space.store.acceptDraftFolder(remote, replacing: current) {
            space.privateTabUpdates()
            if try transfer.store.draftFolder()?.pending == true { requested = true }
        }
        return index.tabs
    }

    private func replica(_ space: PaneWorkspace, _ endpoint: SyncEndpoint) throws -> PrivateTabTransfer {
        let current = generation
        let transfer = try PrivateTabTransfer(space: space, endpoint: endpoint) { [weak self] in
            self?.generation == current
        }
        try transfer.check()
        return transfer
    }

    // A user command waits for only its own upload, and cannot race a second save or close.
    private func claim(_ id: String) async throws -> PaneWorkspace {
        guard commands.insert(id).inserted else { throw SyncFailure.busy }
        let current = generation
        do {
            while active.contains(id) { try await Task.sleep(for: .milliseconds(20)) }
            try Task.checkCancellation()
            guard let owner, current == generation else { throw CancellationError() }
            return owner
        } catch {
            commands.remove(id)
            throw error
        }
    }

    func fetch(_ id: String, endpoint explicit: SyncEndpoint? = nil, revision: Int64? = nil) async throws {
        let space = try await claim(id)
        defer { commands.remove(id) }
        guard let endpoint = explicit ?? endpoint else { throw PrivateTabSyncError.unavailable }
        let transfer = try replica(space, endpoint)
        if let local = try transfer.store.privateRevision(id) {
            let state = try transfer.store.privateTabVersion(id)
            guard local == state.local, let revision, revision > state.remote else { return }
        }
        try await transfer.pull(id)
    }

    func transferVersion(_ item: WorkspaceEntry, endpoint: SyncEndpoint) async throws -> Int64 {
        let space = try await claim(item.id)
        defer { commands.remove(item.id) }
        let transfer = try replica(space, endpoint)
        try transfer.ensureEditable(item.id, automatic: true)
        guard try transfer.store.privateRevision(item.id) == item.revision else { throw PrivateTabSyncError.changed }
        let state = try await transfer.push(item.id, local: item.revision)
        guard state.local == item.revision, state.remote > 0 else { throw PrivateTabSyncError.changed }
        return state.remote
    }

    // The server has already closed this document as part of a workspace transfer.
    func retireTransferred(_ id: String, endpoint: SyncEndpoint) async throws {
        let space = try await claim(id)
        defer { commands.remove(id); wake() }
        let transfer = try replica(space, endpoint)
        guard try transfer.store.privateRevision(id) != nil else { return }
        try transfer.retire(id)
    }

    func close(_ id: String, force: Bool = false, expecting revision: Int64? = nil) async throws {
        let space = try await claim(id)
        defer { commands.remove(id); wake() }
        let store = try space.store.privateTabStore()
        if let revision, try store.privateRevision(id) != revision { throw PrivateTabSyncError.changed }
        guard try !store.savedDocumentIDs().contains(id) else { throw PrivateTabSyncError.changed }
        guard try space.store.syncBinding() != nil else { return try store.removePrivateTab(id) }
        guard let endpoint else {
            guard force else { throw PrivateTabSyncError.confirmationRequired }
            _ = try store.privateTabClient()
            return try store.queuePrivateClose(id, action: .close)
        }
        try await replica(space, endpoint).close(id, force: force)
    }

    func promote(_ id: String, apply: () throws -> Void) async throws {
        let space = try await claim(id)
        defer { commands.remove(id); wake() }
        guard try space.store.syncBinding() != nil else {
            let store = try space.store.privateTabStore()
            try apply()
            try store.removePrivateTab(id)
            return
        }
        guard let endpoint else { throw PrivateTabSyncError.unavailable }
        try await replica(space, endpoint).promote(id, apply: apply)
    }
}
