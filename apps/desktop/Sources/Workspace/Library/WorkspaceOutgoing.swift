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

    func leave(_ space: PaneWorkspace, onFailure: @escaping (SyncFailure) -> Void) throws {
        let log = try CommentStore(space.store)
        let hasComments = try space.access?.canEdit != false && space.sync.comments.canPost && log.pending() != nil
        guard try hasComments || space.store.pendingSync() != nil, let lease = space.lease,
              let worker = space.sync.detachPendingWorker() else {
            space.sync.stop()
            return
        }
        if uploads.count >= 4 { uploads.removeFirst().cancel() }
        uploads.append(Upload(worker: worker, lease: lease))
        let published = space.sync.onFirstSync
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

extension WorkspaceApplication {
    func finishUploads(_ space: PaneWorkspace, library: WorkspaceLibrary) throws {
        guard let id = space.remoteID else { return }
        try outgoing.leave(space) { [weak self, weak library] failure in
            guard let self, let library, current === library else { return }
            if case .authentication = failure {
                library.api.onUnauthorized?(library.api)
            } else {
                library.revoke(id)
                updateExplorers(library)
            }
        }
    }
}
