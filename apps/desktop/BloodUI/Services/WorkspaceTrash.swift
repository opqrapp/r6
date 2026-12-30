import Foundation

extension DesktopService {
    // Blood has saved every buffer and blocks editing while this request is pending.
    // Keep all open leases alive through the server response, including recovery copies.
    func trashWorkspace(_ remote: AccountWorkspace, library: WorkspaceLibrary,
                        current: OpenWorkspace, target: WorkspaceAdministration.Target,
                        document: UInt64, confirmation: String) async throws -> PanelResult {
        let active = current.binding.workspace == remote.id
        let fallback: OpenWorkspace?
        if active {
            if let choice = library.personalDefault, choice.id != remote.id {
                fallback = try await workspaceForTabs(choice, library: library)
            } else {
                fallback = try await library.openDefault()
            }
        } else {
            fallback = nil
        }
        try Task.checkCancellation()
        guard self.library === library, opened?.store === current.store, phase == .ready,
              api == library.api, !library.offline, fallback?.binding.workspace != remote.id
        else { throw AccountError.authentication }
        try target.validate(profile: library.profile, choices: library.choices, trash: library.trash,
                            name: confirmation, document: document)
        let cached = background.values.filter { $0.workspace.binding.workspace == remote.id }
        let live = cached.map(\.workspace) + (active ? [current] : [])
        let leases = try tabs.administration.checkedCopies(of: remote, in: library, live: live)
        defer { withExtendedLifetime((leases, live)) {} }

        let workers = cached + (active ? [BackgroundSpace(workspace: current, tabs: tabs, worker: sync,
                                                         drafts: privateSpace, comments: discussions)] : [])
        for item in workers { item.stop() }
        if active { stopPresence() }
        do {
            try await library.moveToTrash(remote)
        } catch {
            if self.library === library, opened?.store === current.store, phase == .ready {
                for item in workers where item.workspace.store === current.store ||
                    background[item.workspace.store.id] === item {
                    item.resumeAfterFailedTrash()
                }
            }
            throw error
        }
        guard self.library === library, opened?.store === current.store, phase == .ready else {
            throw AccountError.authentication
        }
        for item in cached {
            item.tabs.clean()
            background[item.workspace.store.id] = nil
        }
        if let clip = fileClipboard, live.contains(where: { $0.store.id == clip.store }) { fileClipboard = nil }
        if let fallback {
            // Do not keep the old workspace in changeTabs' background cache.
            tabs.retain([])
            do { try activate(fallback, in: library) }
            catch {
                backgroundAccessFailure(.invalid)
                throw error
            }
        }
        changed = true
        if !live.isEmpty { return PanelResult(rows: [], switched: true) }
        return PanelResult(rows: workspaceRows(library, document: document, current: current.binding.workspace))
    }
}

extension BackgroundSpace {
    fileprivate func resumeAfterFailedTrash() {
        guard let worker else { return }
        worker.start()
        drafts?.privateSync.start(endpoint: worker.endpoint)
        comments?.comments.start(worker.endpoint) { [weak worker] failure in
            worker?.onAccessFailure?(failure)
        }
    }
}
