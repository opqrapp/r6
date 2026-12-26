import Foundation

/// A switch can race the last autosave. Finish that upload without keeping a hidden editor
/// or long-polling inactive spaces. On failure the persistent outbox is retried on reopen.
@MainActor
final class WorkspaceOutgoing {
    private struct Upload {
        let worker: WorkspaceSync
        let lease: WorkspaceLease
        var comments: Task<Void, Never>?

        @MainActor func cancel() {
            worker.stop()
            comments?.cancel()
        }
    }
    private var uploads: [Upload] = []

    func leave(_ owner: WorkspaceWindow, onFailure: @escaping (SyncFailure) -> Void) throws {
        let log = try CommentStore(owner.store)
        let hasComments = try owner.canComment && log.pending() != nil
        guard try hasComments || owner.store.pendingSync() != nil, let lease = owner.lease,
              let worker = owner.syncUI.detachPendingWorker() else {
            owner.syncUI.stop()
            return
        }
        if uploads.count >= 4 { uploads.removeFirst().cancel() }
        uploads.append(Upload(worker: worker, lease: lease))
        let published = owner.syncUI.onFirstSync
        worker.onAccessFailure = onFailure
        worker.onStatus = { [weak self, weak worker] status in
            switch status {
            case .checking, .pending: return
            case .synced, .offline, .conflict, .stopped:
                guard let self, let worker else { return }
                worker.stop()
                if status == .synced { published?() }
                if status == .synced && hasComments {
                    finishComments(log, worker: worker, onFailure: onFailure)
                } else {
                    uploads.removeAll { $0.worker === worker }
                }
            }
        }
        worker.wake()
    }

    // An outgoing thread can refer to a brand-new row. Send it only after the document.
    private func finishComments(_ log: CommentStore, worker: WorkspaceSync,
                                onFailure: @escaping (SyncFailure) -> Void) {
        guard let index = uploads.firstIndex(where: { $0.worker === worker }) else { return }
        uploads[index].comments = Task { [weak self] in
            defer { self?.uploads.removeAll { $0.worker === worker } }
            do { try await CommentSync(log: log, endpoint: worker.endpoint).drain() }
            catch {
                guard !Task.isCancelled else { return }
                if case SyncFailure.authentication = error { onFailure(.authentication) }
                else { NSLog("전환한 공간의 댓글 전송 대기: %@", error.localizedDescription) }
            }
        }
    }

    func cancel(path: String) {
        uploads.removeAll { item in
            guard item.worker.store.url.path == path else { return false }
            item.cancel()
            return true
        }
    }

    func cancel(remoteID: String) {
        for item in uploads where item.worker.endpoint.binding.workspace == remoteID {
            cancel(path: item.worker.store.url.path)
        }
    }

    func cancelAll() {
        for item in uploads { item.cancel() }
        uploads.removeAll()
    }
}
