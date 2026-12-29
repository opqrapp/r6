import AppKit

extension WorkspaceApplication {
    var openSpaces: [PaneWorkspace] {
        var result = [String: PaneWorkspace]()
        for window in windows {
            for space in window.hostedSpaces.values { result[space.store.id] = space }
        }
        return Array(result.values)
    }

    /// Reuse the lease without activating a window just because it contains a sibling document.
    func documentSpace(_ choice: WorkspaceChoice, library: WorkspaceLibrary) async throws -> PaneWorkspace {
        try requireCurrent(library)
        let latest = try library.currentChoice(choice)
        if let copy = latest.copy {
            outgoing.cancel(path: copy.path)
            if let space = openSpaces.first(where: { $0.store.url.path == copy.path }) {
                guard space.store.id == copy.localID, space.remoteID == latest.id,
                      space.windows.allSatisfy({ $0.window?.isExcludedFromWindowsMenu == false }) else {
                    throw AccountError.notFound
                }
                return space
            }
        }
        let opened = try await library.openChoice(latest)
        try requireCurrent(library)
        guard opened.binding.account?.organizationID == latest.organizationID,
              latest.copy?.remoteID == nil || opened.binding.workspace == latest.id else {
            throw WorkspaceStoreError.conflict
        }
        return try documentSpace(opened, library: library)
    }

    func documentSpace(_ opened: OpenWorkspace, library: WorkspaceLibrary) throws -> PaneWorkspace {
        guard !openSpaces.contains(where: { $0.store.id == opened.store.id }) else { throw WorkspaceStoreError.conflict }
        let name = library.displayName(for: opened.store.url) ?? opened.store.name
        let space = PaneWorkspace(opened, name: name)
        space.publish(try opened.store.entries())
        try space.sync.prepare()
        if let binding = space.sync.binding {
            guard binding == opened.binding else { throw SyncFailure.invalid }
            space.access = library.access(for: binding, at: space.store.url)
            _ = try SyncEndpoint(api: library.api, binding: binding)
        }
        return space
    }

    // A link or search result can reach this Mac before the document's first sync.
    func ensureDocument(_ id: String, in space: PaneWorkspace, library: WorkspaceLibrary) async throws {
        guard space.byID[id]?.kind != .document, !library.offline, !space.sync.paused,
              let binding = space.sync.binding else { return }
        if space.windows.isEmpty {
            let endpoint = try SyncEndpoint(api: library.api, binding: binding, accessChecks: library.workspaceChecks)
            let worker = WorkspaceSync(store: space.store, endpoint: endpoint)
            worker.canPush = space.access?.canEdit ?? true
            try await worker.synchronize()
            try requireCurrent(library)
            space.publish(try space.store.entries())
        } else {
            space.sync.requestChanges()
            for _ in 0..<30 where space.byID[id] == nil {
                try await Task.sleep(for: .milliseconds(150))
                try requireCurrent(library)
            }
        }
        guard space.lease != nil else { throw CancellationError() }
    }

    func requireOpen(_ owner: WorkspaceWindow, library: WorkspaceLibrary) throws {
        try requireCurrent(library)
        guard windows.contains(where: { $0 === owner }), owner.window?.isExcludedFromWindowsMenu == false,
              !owner.importing, owner.window?.attachedSheet == nil else { throw CancellationError() }
    }

    @discardableResult
    func openTab(_ document: String, in space: PaneWorkspace, from owner: WorkspaceWindow,
                 preview: Bool, library: WorkspaceLibrary) throws -> WorkspaceWindow {
        try requireOpen(owner, library: library)
        guard space.lease != nil else { throw CancellationError() }
        let target = space.owner(of: document, preferring: owner)?.window ?? owner
        try requireOpen(target, library: library)
        try target.openDocument(document, in: space, preview: preview)
        try authorize(target, library: library)
        if target !== owner { target.window?.makeKeyAndOrderFront(nil) }
        return target
    }

    /// Operations on a folder need its workspace's editor commands, but keep this window's layout.
    func showSpace(_ space: PaneWorkspace, from owner: WorkspaceWindow,
                   library: WorkspaceLibrary) throws -> WorkspaceWindow {
        if owner.space === space { return owner }
        let previous = UserDefaults.standard.string(forKey: "r6.document." + space.store.id)
        let existing = owner.paneLayout.tabIDs.compactMap { owner.panes.contents[$0] }.first { $0.space === space }
        let documents = space.entries.filter { $0.kind == .document }
        let preferred = documents.first { $0.id == previous } ?? documents.first
        guard let document = existing?.session.id ?? preferred?.id else { throw AccountError.notFound }
        return try openTab(document, in: space, from: owner, preview: true, library: library)
    }
}

extension WorkspaceWindow {
    func reopenWorkspace(_ localID: String, action: @escaping (PaneWorkspace) throws -> Void) throws {
        if let existing = (finding.application?.openSpaces ?? openSpaces).first(where: { $0.store.id == localID }) {
            try action(existing)
            return
        }
        guard let app = finding.application, app.operation == nil,
              let choice = app.current?.choices.first(where: { $0.copy?.localID == localID }) else {
            throw AccountError.notFound
        }
        app.runOperation { [weak self] library in
            guard let self else { return }
            let destination = try await app.documentSpace(choice, library: library)
            try app.requireOpen(self, library: library)
            guard destination.store.id == localID else { throw AccountError.notFound }
            try action(destination)
            if self.space === destination { try app.authorize(self, library: library) }
        }
    }
}
