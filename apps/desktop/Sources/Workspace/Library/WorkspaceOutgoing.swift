import Foundation

/// A switch can race the last autosave. Finish that upload without keeping a hidden editor
/// or long-polling inactive spaces. On failure the persistent outbox is retried on reopen.
@MainActor
final class WorkspaceOutgoing {
    private struct Upload {
        let worker: WorkspaceSync
        let lease: WorkspaceLease
    }
    private var uploads: [Upload] = []

    func leave(_ owner: WorkspaceWindow, onFailure: @escaping (SyncFailure) -> Void) throws {
        guard try owner.store.pendingSync() != nil, let lease = owner.lease,
              let worker = owner.syncUI.detachPendingWorker() else {
            owner.syncUI.stop()
            return
        }
        if uploads.count >= 4 { uploads.removeFirst().worker.stop() }
        uploads.append(Upload(worker: worker, lease: lease))
        let published = owner.syncUI.onFirstSync
        worker.onAccessFailure = onFailure
        worker.onStatus = { [weak self, weak worker] status in
            switch status {
            case .checking, .pending: return
            case .synced, .offline, .conflict, .stopped:
                guard let self, let worker else { return }
                worker.stop()
                uploads.removeAll { $0.worker === worker }
                if status == .synced { published?() }
            }
        }
        worker.wake()
    }

    func cancel(path: String) {
        uploads.removeAll { item in
            guard item.worker.store.url.path == path else { return false }
            item.worker.stop()
            return true
        }
    }

    func cancel(remoteID: String) {
        for item in uploads where item.worker.endpoint.binding.workspace == remoteID {
            cancel(path: item.worker.store.url.path)
        }
    }

    func cancelAll() {
        for item in uploads { item.worker.stop() }
        uploads.removeAll()
    }
}
