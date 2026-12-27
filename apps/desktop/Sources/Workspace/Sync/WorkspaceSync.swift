import Foundation
import Network

/// Sync uses the window's connection. Await a pending autosave before accessing it.
/// Only a long poll or retry sleep may be interrupted by a new local commit.
@MainActor
final class WorkspaceSync {
    let store: WorkspaceStore
    let endpoint: SyncEndpoint
    var onAccessFailure: ((SyncFailure) -> Void)?
    var onStatus: ((SyncStatus) -> Void)?
    var canApply: ((Set<String>) -> Bool)?
    var willApply: ((SyncOperation, Set<String>) throws -> Void)?
    var onApplied: ((Set<String>, String?) -> Void)?
    var onTransfer: (() -> Void)?
    var canPush = true

    private var task: Task<Void, Never>?
    private var path: NWPathMonitor?
    private var waiting = false
    private var blocked = false
    private var retrySeconds = 1

    init(store: WorkspaceStore, endpoint: SyncEndpoint) {
        self.store = store
        self.endpoint = endpoint
    }

    func start() {
        guard path == nil else { return }
        let monitor = NWPathMonitor()
        path = monitor
        store.onSyncQueued = { [weak self] in
            guard let self, !self.blocked else { return }
            self.onStatus?(.pending)
            self.wake()
        }
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in
                guard let self, self.retrySeconds > 1 else { return }
                self.wake()
            }
        }
        monitor.start(queue: DispatchQueue(label: "r6.sync.network"))
        onStatus?(.checking)
        wake()
    }

    func stop() {
        path?.cancel()
        path = nil
        task?.cancel()
        task = nil
        waiting = false
        store.onSyncQueued = nil
    }

    func wake() {
        guard path != nil, task == nil || waiting else { return }
        task?.cancel()
        blocked = false
        schedule()
    }

    private func schedule(wait: Bool = false, delay: Duration = .zero) {
        waiting = wait || delay > .zero
        task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                if delay > .zero {
                    try await Task.sleep(for: delay)
                    waiting = false
                }
                try await drain(wait: wait)
                try Task.checkCancellation()
                retrySeconds = 1
                schedule(wait: true)
            } catch {
                if !Task.isCancelled { handle(error) }
            }
        }
    }

    private func handle(_ error: Error) {
        task = nil
        waiting = false
        switch error {
        case SyncFailure.authentication, SyncFailure.rejected(404), SyncFailure.rejected(403):
            blocked = true
            onStatus?(.stopped(error.localizedDescription))
            if let failure = error as? SyncFailure { onAccessFailure?(failure) }
        case SyncFailure.busy:
            onStatus?(.pending)
            schedule(delay: .milliseconds(250))
        case is URLError, SyncFailure.temporary:
            onStatus?(.offline)
            if path != nil { schedule(delay: .seconds(retrySeconds)) }
            retrySeconds = min(60, retrySeconds * 2)
        case WorkspaceStoreError.conflict:
            blocked = true
            onStatus?(.conflict)
        default:
            blocked = true
            onStatus?(.stopped(error.localizedDescription))
        }
    }

    /// Single pass for callers not running the continuous worker.
    func synchronize() async throws {
        guard task == nil else { throw SyncFailure.busy }
        try await drain(wait: false)
    }

    private func ensureCurrent() async throws {
        await store.waitForPendingWrite()
        try Task.checkCancellation()
        guard try store.syncBinding() == endpoint.binding else { throw CancellationError() }
    }

    private func drain(wait: Bool) async throws {
        guard let checks = endpoint.accessChecks else { return try await transfer(wait: wait) }
        let check = checks.begin(endpoint.binding.workspace)
        defer { checks.finish(check) }
        do {
            try await transfer(wait: wait)
        } catch SyncFailure.rejected(404) where !checks.isCurrent(check) {
            // The denial may predate rejoining, even during a submit or attachment transfer.
            // Start once from the stored cursor to read receipts before resending pending edits.
            try await transfer(wait: false)
        }
    }

    private func transfer(wait: Bool) async throws {
        var longPoll = wait
        var received = false
        var receipt: Int64?
        var rejected: (cursor: Int64, payload: String)?
        while true {
            try await ensureCurrent()
            let cursor = try store.syncCursor()
            let page = try await endpoint.changes(after: cursor, wait: longPoll)
            longPoll = false
            try await ensureCurrent()
            waiting = false
            guard try store.syncCursor() == cursor else { continue }

            for event in page.events { try await apply(event) }
            if !page.events.isEmpty { received = true }
            if page.hasMore { continue }
            let through = try store.syncCursor()
            if let receipt, through < receipt { throw SyncFailure.invalid }
            if let rejected, rejected.cursor == through {
                guard try store.repairRejectedNames(rejected.payload, conflict: true) else {
                    throw WorkspaceStoreError.conflict
                }
            }
            guard var payload = try store.pendingSync() else {
                // An empty log cannot be a successfully downloaded workspace.
                guard through > 0 else { throw WorkspaceStoreError.conflict }
                onStatus?(.synced)
                // A nonempty pull acknowledges our own writes as well as remote edits.
                if received { onTransfer?() }
                return
            }
            guard canPush else {
                onStatus?(.stopped("보기 전용입니다. 미전송 변경 사항은 이 Mac에 보관됩니다."))
                return
            }
            if page.supportsCRDT != true {
                // Older servers reject unknown fields. Negotiate before the first
                // POST, after reading every receipt that could already exist.
                guard endpoint.binding.account?.documentID == nil else { throw SyncFailure.invalid }
                if try store.prepareLegacyQueue() {
                    guard let previous = try store.pendingSync() else { throw SyncFailure.invalid }
                    payload = previous
                }
            }
            onStatus?(.pending)
            let operation = try await endpoint.decode(payload)
            try await ensureCurrent()
            for asset in operation.assets {
                guard let file = try store.syncAssetURL(asset) else { throw WorkspaceStoreError.missingAsset }
                try await endpoint.upload(asset, from: file)
                try await ensureCurrent()
            }
            do {
                // A POST receipt may skip peer events. Only ordered GET results advance the cursor.
                receipt = try await endpoint.submit(payload)
                guard let receipt, receipt > through else { throw SyncFailure.invalid }
                rejected = nil
            } catch SyncFailure.rejected(400) {
                try await ensureCurrent()
                guard try store.repairRejectedNames(payload, conflict: false) else { throw SyncFailure.rejected(400) }
                rejected = nil
            } catch WorkspaceStoreError.conflict {
                // Another writer may have committed between GET and POST. Pull before deciding
                // whether the pending edit can be rebased on an independent row change.
                rejected = (through, payload)
            }
        }
    }

    private func apply(_ event: SyncEvent) async throws {
        let operation = event.operation
        try await ensureCurrent()
        if let pending = try store.pendingSync(), pending.utf8.elementsEqual(event.payload.utf8) {
            try store.receiveSync(event, files: [:])
            return
        }
        var ids = try store.affectedSyncEntries(operation)
        guard canApply?(ids) != false else { throw SyncFailure.busy }
        var files: [String: URL] = [:]
        defer {
            for url in files.values { try? FileManager.default.removeItem(at: url) }
        }
        for asset in operation.assets {
            if let local = try store.syncAssetURL(asset) {
                try await asset.verifyExisting(local)
            } else {
                files[asset.hash] = try await endpoint.fetch(asset)
            }
            try await ensureCurrent()
        }
        // The user may have started composing while a large attachment was downloading.
        ids = try store.affectedSyncEntries(operation)
        guard canApply?(ids) != false else { throw SyncFailure.busy }
        try willApply?(operation, ids)
        let textRow = try store.receiveSync(event, files: files)
        onApplied?(ids, textRow)
    }
}

private extension SyncEndpoint {
    func decode(_ payload: String) async throws -> SyncOperation {
        guard payload.utf8.count <= SyncOperation.maxBytes else { throw SyncFailure.size }
        let operation = try SyncOperation.decode(payload)
        try operation.validate(for: binding)
        return operation
    }
}
