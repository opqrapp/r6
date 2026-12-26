import Foundation
import Synchronization

struct WorkspaceSaveRequest: Sendable {
    let id: String
    let revision: Int64
    enum Changes: Sendable {
        case content([WorkspaceRow], hints: [String: CRDTEditHint] = [:])
        case splice(WorkspaceSplice)
        case full([WorkspaceRow])
    }
    let changes: Changes

    func apply(to store: WorkspaceStore) throws -> Int64 {
        switch changes {
        case let .content(rows, hints): try store.saveContent(id, revision: revision, rows: rows, hints: hints)
        case .splice(let splice): try store.save(id, revision: revision, splice: splice)
        case .full(let rows): try store.save(id, revision: revision, rows: rows)
        }
    }
}

// Once submitted, a write must finish even if the initiating UI task is cancelled.
// Closing or switching documents can join without waiting for a main-actor callback.
final class WorkspaceCommit: Sendable {
    struct Receipt: Sendable {
        let revision: Int64
        let queued: Bool
    }

    private let done = DispatchGroup()
    private let result = Mutex<Result<Receipt, Error>?>(nil)

    fileprivate init(on queue: DispatchQueue, write: @escaping @Sendable () throws -> Receipt) {
        done.enter()
        queue.async { [self] in
            let outcome = Result { try write() }
            result.withLock { $0 = outcome }
            done.leave()
        }
    }

    var running: Bool { done.wait(timeout: .now()) == .timedOut }

    func join() { done.wait() }

    func wait() throws -> Receipt {
        join()
        return try result.withLock { outcome in
            guard let outcome else { throw WorkspaceStoreError.corrupt }
            return try outcome.get()
        }
    }

    @MainActor func finished() async {
        guard running else { return }
        await withCheckedContinuation { continuation in
            // Resume directly from a worker. Only the awaiting task needs the main actor.
            done.notify(queue: .global(qos: .userInitiated)) { @Sendable in continuation.resume() }
        }
    }
}

final class WorkspaceWriter: Sendable {
    private let queue = DispatchQueue(label: "r6.workspace.autosave", qos: .userInitiated)
    private let connection = Mutex<WorkspaceStore?>(nil)

    func submit(_ request: WorkspaceSaveRequest, url: URL, workspace: String,
                beforeCommit: (@Sendable () throws -> Void)?) -> WorkspaceCommit {
        WorkspaceCommit(on: queue) { [self] in
            try connection.withLock { cached in
                let store = try cached ?? WorkspaceStore(url: url, create: false)
                guard store.id == workspace else { throw WorkspaceStoreError.conflict }
                cached = store
                var queued = false
                store.onSyncQueued = { queued = true }
                store.db.beforeCommit = beforeCommit
                defer {
                    store.db.beforeCommit = nil
                    store.onSyncQueued = nil
                }
                let revision = try request.apply(to: store)
                return WorkspaceCommit.Receipt(revision: revision, queued: queued)
            }
        }
    }
}
