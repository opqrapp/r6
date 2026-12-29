import Foundation

/// A switch can race the last autosave. Finish that upload without keeping a hidden editor
/// or long-polling inactive spaces. On failure the persistent outbox is retried on reopen.
@MainActor
final class WorkspaceOutgoing {
    private struct Upload {
        let worker: WorkspaceSync
        let lease: WorkspaceLease
        var pending: Task<Void, Never>?

        @MainActor func cancel() {
            worker.stop()
            pending?.cancel()
        }
    }
    private var uploads: [Upload] = []

    func leave(_ space: PaneWorkspace, onFailure: @escaping (SyncFailure) -> Void) throws {
        let log = try CommentStore(space.store)
        let hasComments = try space.access?.canEdit != false && space.sync.comments.canPost && log.pending() != nil
        let needsWorker = try hasComments || space.store.pendingSync() != nil
        let drafts = try space.privateSync.pendingUpload()
        guard needsWorker || drafts != nil, let lease = space.lease,
              let worker = space.sync.detachPendingWorker() else {
            space.sync.stop()
            return
        }
        if uploads.count >= 4 { uploads.removeFirst().cancel() }
        uploads.append(Upload(worker: worker, lease: lease))
        guard needsWorker else {
            worker.stop()
            finishPending(comments: nil, drafts: drafts, worker: worker, onFailure: onFailure)
            return
        }
        let published = space.sync.onFirstSync
        worker.onAccessFailure = onFailure
        worker.onStatus = { [weak self, weak worker] status in
            switch status {
            case .checking, .pending: return
            case .synced, .offline, .conflict, .stopped:
                guard let self, let worker else { return }
                worker.stop()
                if status == .synced { published?() }
                if status == .synced && (hasComments || drafts != nil) {
                    finishPending(comments: hasComments ? log : nil, drafts: drafts, worker: worker, onFailure: onFailure)
                } else {
                    uploads.removeAll { $0.worker === worker }
                }
            }
        }
        worker.wake()
    }

    // An outgoing thread can refer to a brand-new row. Send it only after the document.
    private func finishPending(comments: CommentStore?, drafts: (@MainActor () async throws -> Void)?,
                               worker: WorkspaceSync, onFailure: @escaping (SyncFailure) -> Void) {
        guard let index = uploads.firstIndex(where: { $0.worker === worker }) else { return }
        uploads[index].pending = Task { [weak self] in
            defer { self?.uploads.removeAll { $0.worker === worker } }
            if let comments {
                do { try await CommentSync(log: comments, endpoint: worker.endpoint).drain() }
                catch {
                    guard !Task.isCancelled else { return }
                    if case SyncFailure.authentication = error { return onFailure(.authentication) }
                    NSLog("전환한 공간의 댓글 전송 대기: %@", error.localizedDescription)
                }
            }
            guard let drafts, !Task.isCancelled else { return }
            do { try await drafts() }
            catch {
                guard !Task.isCancelled else { return }
                if case SyncFailure.authentication = error { onFailure(.authentication) }
                else { NSLog("전환한 공간의 초안 전송 대기: %@", error.localizedDescription) }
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
