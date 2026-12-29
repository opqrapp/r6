import Foundation

extension PrivateTabTransfer {
    func close(_ id: String, force: Bool) async throws {
        try ensureEditable(id)
        let version = try store.privateTabVersion(id)
        guard let local = try store.privateRevision(id), !version.pendingClose else { return }
        do {
            try await endpoint.updatePrivateTab(id, clientID: client, base: version.remote, action: .close, force: force)
        } catch SyncFailure.rejected(410) {
            // A close on a peer must not silently discard this device's unseen changes.
            guard local == version.local || force else { throw PrivateTabSyncError.confirmationRequired }
        } catch WorkspaceStoreError.conflict {
            throw PrivateTabSyncError.changed
        } catch SyncFailure.rejected(423) {
            throw force ? PrivateTabSyncError.changed : PrivateTabSyncError.confirmationRequired
        } catch is URLError, SyncFailure.temporary {
            try verifyCurrent(id, local: local)
            guard force else { throw PrivateTabSyncError.confirmationRequired }
            try store.queuePrivateClose(id, action: .close)
            return
        }
        try verifyCurrent(id, local: local)
        try store.db.transaction {
            try store.deletePrivateRows(id)
            try store.recordPrivateTab(id, nil)
        }
    }

    private func verifyCurrent(_ id: String, local: Int64) throws {
        try ensureEditable(id)
        guard try store.privateRevision(id) == local else { throw PrivateTabSyncError.changed }
    }

    func promote(_ id: String, apply: () throws -> Void) async throws {
        try ensureEditable(id)
        guard let local = try store.privateRevision(id), try space.store.privateRevision(id) == nil else {
            throw PrivateTabSyncError.changed
        }
        let version: PrivateTabVersion
        do {
            version = try await push(id, local: local)
            try verifyCurrent(id, local: local)
            try await endpoint.updatePrivateTab(id, clientID: client, base: version.remote, action: .seal)
        } catch WorkspaceStoreError.conflict, SyncFailure.rejected(410), SyncFailure.rejected(423) {
            throw PrivateTabSyncError.changed
        } catch is URLError {
            throw PrivateTabSyncError.unavailable
        }

        // Recovery checks the root for this same ID before choosing release or finish.
        do {
            try verifyCurrent(id, local: local)
            try apply()
        } catch {
            if (try? space.store.privateRevision(id)) == nil {
                _ = try? await endpoint.updatePrivateTab(id, clientID: client, base: version.remote, action: .release)
            }
            throw error
        }
        do {
            try store.queuePrivateClose(id, action: .finish)
            try await flush(id, version: store.privateTabVersion(id))
        } catch {
            // The ordinary document has already committed. Retrying its insertion would duplicate it.
            NSLog("개인 탭 저장 완료 전송 대기 %@", error.localizedDescription)
        }
    }

    func flush(_ id: String, version: PrivateTabVersion) async throws {
        guard let action = version.pending, version.pendingClose else { throw SyncFailure.invalid }
        do {
            try await endpoint.updatePrivateTab(id, clientID: client, base: version.remote,
                                                action: action, force: action == .close)
        } catch SyncFailure.rejected(410) {
            // The peer already retired this ID.
        } catch WorkspaceStoreError.conflict where action == .close {
            try check()
            let content = try await endpoint.privateTabContent(id)
            try check()
            if content.digest == version.sentDigest {
                // The write preceding this offline close committed but its receipt was lost.
                var retry = version
                retry.remote = content.revision
                try store.recordPrivateTab(id, retry)
            } else {
                // A newer edit on a peer wins over a stale offline deletion.
                try store.recordPrivateTab(id, nil)
                try await pull(id)
            }
            return
        }
        try check()
        try store.recordPrivateTab(id, nil)
    }
}
