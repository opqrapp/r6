import Foundation

extension BackgroundSpace {
    func store(for item: WorkspaceEntry) throws -> WorkspaceStore {
        guard item.kind == .document else { throw WorkspaceStoreError.invalidEntry }
        return try item.isPrivateEntry ? workspace.store.privateTabStore() : workspace.store
    }

    func entry(_ handle: UInt64) throws -> WorkspaceEntry {
        guard let id = tabs.keys[handle],
              let item = try workspace.store.explorerEntries().first(where: { $0.id == id }) else {
            throw WorkspaceStoreError.invalidEntry
        }
        return item
    }

    func stop() {
        worker?.stop()
        drafts?.privateSync.stop()
        comments?.stop()
    }
}

extension DesktopService {
    func backgroundSpace(for id: UInt64) throws -> BackgroundSpace? {
        guard tabs.keys[id] == nil,
              let space = background.values.first(where: { $0.tabs.keys[id] != nil }) else { return nil }
        guard phase == .ready, let library, api == library.api else { throw AccountError.authentication }
        try space.validate(in: library)
        return space
    }

    func reloadBackground(_ space: BackgroundSpace, id: UInt64) throws -> Data {
        let item = try space.entry(id)
        let store = try space.store(for: item)
        let document = try DesktopDocument(store.load(item.id))
        let bytes = try document.bytes
        space.tabs.documents[item.id] = document
        return bytes
    }

    func backgroundChanges() throws -> [UInt64] {
        guard let library else { return [] }
        var stale = [UInt64]()
        for space in background.values where space.invalidated {
            try space.validate(in: library)
            for item in try space.workspace.store.explorerEntries() {
                guard let document = space.tabs.documents[item.id], document.revision != item.revision,
                      let handle = space.tabs.identifiers[item.id] else { continue }
                stale.append(handle)
            }
        }
        return stale
    }

    // Keep each worker on its original lease and grant. No callback may
    // implicitly use the newly selected workspace to decide whether to apply.
    func keepSyncing(_ cached: BackgroundSpace, in library: WorkspaceLibrary) {
        guard let worker = cached.worker else { return }
        worker.onApplied = { [weak self, weak cached] _, _ in
            cached?.invalidated = true
            self?.changed = true
        }
        worker.onStatus = nil
        worker.canApply = { [weak self, weak cached, weak library] ids in
            guard let self, let cached, let library, self.library === library,
                  background[cached.workspace.store.id] === cached else { return false }
            return cached.tabs.editing.isDisjoint(with: ids)
        }
        worker.onAccessFailure = { [weak self, weak cached] failure in
            guard let self, let cached, background[cached.workspace.store.id] === cached else { return }
            backgroundAccessFailure(failure)
        }
        worker.wake()
    }
}
