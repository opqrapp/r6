import AppKit

extension PaneWorkspace {
    func saveBeforeAccessChange() throws {
        guard windows.allSatisfy({ !$0.importing && $0.window?.attachedSheet == nil }) else {
            throw WorkspaceIssue("가져오기나 편집 작업을 마친 뒤 다시 시도하세요.")
        }
        for session in sessions {
            guard let host = owner(of: session.id) else { throw SyncFailure.busy }
            try host.window.saveSession(session)
        }
    }

    func updateAccess(_ grant: CollaborationAccess?) {
        guard access != grant else { return }
        access = grant
        sync.setCanPush(grant?.canEdit ?? true)
        for owner in windows { owner.setEditingAccess() }
    }
}

extension WorkspaceWindow {
    func containsWorkspace(in ids: Set<String>) -> Bool {
        hostedSpaces.values.contains { $0.remoteID.map(ids.contains) == true }
    }

    /// On loss of access, leave the other workspaces in their existing panes.
    func removeWorkspaceTabs(_ ids: Set<String>) -> Bool {
        let removed = paneLayout.tabIDs.filter { id in
            panes.contents[id]?.space.remoteID.map(ids.contains) == true
        }
        // Closing find may already have discarded the only tab of a revoked workspace.
        if removed.isEmpty { return !containsWorkspace(in: ids) }
        guard removed.count < paneLayout.tabs.count, !importing else { return false }
        var layout = paneLayout
        do {
            for id in removed {
                guard let content = panes.contents[id], layout.closeTab(id) else { return false }
                try saveSession(content.session)
            }
        } catch {
            window?.subtitle = error.localizedDescription
            return false
        }
        let switching = layout.activeTab != paneLayout.activeTab
        if switching {
            clearFindHighlight()
            window?.makeFirstResponder(nil)
        }
        let local = Set(removed.compactMap { panes.contents[$0]?.space.store.id })
        closedPanes.removeAll { local.contains($0.localID) }
        for id in removed { panes.release(id) }
        applyLayout(layout, replacing: switching)
        return true
    }
}

extension WorkspaceApplication {
    func authorize(_ window: WorkspaceWindow, library: WorkspaceLibrary) throws {
        let space = window.space
        guard let binding = space.sync.binding else { return }
        window.collaboration.configure(in: window, library: library, binding: binding)
        try authorize(space, library: library)
        if space.sync.running { window.collaboration.start() }
    }

    func authorize(_ space: PaneWorkspace, library: WorkspaceLibrary) throws {
        guard let binding = space.sync.binding, space.sync.endpoint == nil else { return }
        let api = library.api
        space.updateAccess(library.access(for: binding, at: space.store.url))
        if try space.store.syncCursor() == 0 {
            space.sync.onFirstSync = { [weak self, weak library] in
                guard let self, let library, current === library,
                      !library.available.contains(where: { $0.id == binding.workspace }) else { return }
                refreshExplorer(library)
            }
        }
        space.sync.onAccessFailure = { [weak self, weak space, weak library] failure in
            guard let self, let space, let library, current === library else { return }
            if case .authentication = failure { api.onUnauthorized?(api) }
            else { revoke(space) }
        }
        try space.sync.authorize(SyncEndpoint(api: api, binding: binding, accessChecks: library.workspaceChecks))
    }

    func unlock(_ window: WorkspaceWindow, library: WorkspaceLibrary) async throws {
        for space in window.hostedSpaces.values {
            guard let binding = try WorkspaceStore.readBinding(space.store.db),
                  binding.account?.userID == library.api.userID else { throw AccountError.notFound }
            do {
                let remote = try await library.verifiedWorkspace(binding.workspace)
                try requireCurrent(library)
                guard try library.binding(for: remote) == binding else { throw AccountError.notFound }
            } catch AccountError.notFound {
                revoke(space)
                guard windows.contains(where: { $0 === window }) else { return }
                if window.containsWorkspace(in: [binding.workspace]) { return }
            }
        }
        guard windows.contains(where: { $0 === window }) else { return }
        for space in window.hostedSpaces.values { try authorize(space, library: library) }
        try authorize(window, library: library)
        window.window?.isExcludedFromWindowsMenu = false
        connectExplorer(window, library: library)
        window.showWindow(nil)
        refreshExplorer(library)
    }
}
