import Foundation

@MainActor
final class DesktopDraftClose {
    private struct Prompt: Encodable {
        let name: String
        let synced: Bool
        let token: UUID
    }

    private struct Target {
        let store: WorkspaceStore
        let item: WorkspaceEntry
        let handle: UInt64
        let prompt: Prompt
    }

    private var target: Target?
    private var task: Task<Void, Never>?
    private var result: Result<Void, Error>?

    func prepare(_ service: DesktopService, handle: UInt64) throws -> Data {
        guard task == nil else { throw SyncFailure.busy }
        target = nil
        let store = try service.requireStore(write: true)
        let item = try service.entry(handle)
        guard item.kind == .document, item.isDraft,
              service.documents[item.id]?.revision == item.revision else { throw WorkspaceStoreError.conflict }
        let prompt = try Prompt(name: item.name, synced: store.syncBinding() != nil, token: UUID())
        target = Target(store: store, item: item, handle: handle, prompt: prompt)
        return try JSONEncoder().encode(prompt)
    }

    func answer(_ service: DesktopService, handle: UInt64, token: String, confirmed: Bool) throws {
        guard task == nil, let target, target.handle == handle,
              UUID(uuidString: token) == target.prompt.token else { throw WorkspaceStoreError.invalidEntry }
        self.target = nil
        guard confirmed else { return }
        let item = target.item
        let store = try service.requireStore(write: true)
        guard store === target.store, try service.entry(handle) == item,
              try (store.syncBinding() != nil) == target.prompt.synced,
              service.documents[item.id]?.revision == item.revision,
              !service.editing.contains(item.id) else { throw PrivateTabSyncError.changed }

        // Reuse main's revision check, offline outbox and remote close path.
        let context = service.privateSpace ?? DesktopPrivateTabs(store: store, service: service)
        guard context.store === store else { throw PrivateTabSyncError.changed }
        task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                guard try service.requireStore(write: true) === store,
                      try service.entry(handle) == item, !service.editing.contains(item.id) else {
                    throw PrivateTabSyncError.changed
                }
                try await context.privateSync.close(item.id, force: true, expecting: item.revision)
                context.privateTabUpdates()
                self?.result = .success(())
            } catch {
                self?.result = .failure(error)
            }
        }
    }

    func poll() throws -> Data {
        guard let result else { return Data() }
        self.result = nil
        task = nil
        try result.get()
        return Data("closed".utf8)
    }
}
