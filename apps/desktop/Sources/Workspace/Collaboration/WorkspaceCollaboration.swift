import AppKit

/// The grant belongs to the open account and workspace. Presence belongs to this window only.
@MainActor
final class WorkspaceCollaboration {
    private weak var owner: WorkspaceWindow?
    private weak var library: WorkspaceLibrary?
    private var workspace: String?
    private(set) var access: CollaborationAccess?
    private var polling: Task<Void, Never>?
    private var sharing: SharingPanel?
    private var lastSequence: Int64?
    private var connected = false

    func configure(in owner: WorkspaceWindow, library: WorkspaceLibrary, binding: SyncBinding) {
        guard binding.account?.userID == library.api.userID, binding.server == library.api.server,
              binding.workspace == owner.remoteID else { return }
        self.owner = owner
        self.library = library
        workspace = binding.workspace
        let grant = library.access(for: binding, at: owner.store.url)
        apply(grant)
        if connected { start() }
    }

    private func apply(_ grant: CollaborationAccess?) {
        guard let owner else { return }
        let previous = access
        access = grant
        owner.space.updateAccess(grant)
        owner.detail.presence.configure(email: grant == nil ? nil : library?.profile.email,
                                        role: grant?.role.rawValue, userID: library?.api.userID)
        owner.setEditingAccess()
        if previous != grant {
            owner.syncUI.setCanPush(grant?.canEdit ?? true)
            sharing?.close()
        }
    }

    func start() {
        connected = true
        guard polling == nil, access != nil, let api = library?.api, let workspace else { return }
        polling = Task { [weak self] in
            var last: PresenceLocation?
            var supportsAnchors = false
            var lastSent = -TimeInterval.infinity
            var nextCatalogCheck: TimeInterval = 0
            var failures = 0
            while !Task.isCancelled {
                guard let self, let owner = self.owner, let library = self.library else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if now >= nextCatalogCheck, owner.windowIsActive {
                    // Invitations must also appear while no document is open.
                    nextCatalogCheck = now + 3
                    (NSApp.delegate as? WorkspaceApplication)?.checkShares()
                }
                let ui = owner.detail.presence
                // A second visible window can be watching the same block without being key.
                let collaborating = !ui.peers.isEmpty
                let heartbeat = collaborating ? 0.22 : 1.25
                do {
                    if let here = ui.snapshot(for: owner, anchored: supportsAnchors && collaborating),
                       here != last || now - lastSent >= heartbeat {
                        let revision = library.accessRevision
                        // A find preview may temporarily activate even an existing tab.
                        let active = here.activity != .idle && owner.finding.tabs == nil && owner.finding.preview == nil
                        let request = ui.visit.request(active: active, canEdit: access?.canEdit == true, now: now)
                        let page = try await api.presence(here, in: workspace, view: request)
                        try Task.checkCancellation()
                        supportsAnchors = page.supportsAnchors == true
                        if owner.currentID == here.documentID, owner.current?.isPrivateTab != true {
                            if let request { ui.visit.acknowledged(request, now: now) }
                            receivePresence(page, since: revision, requestedViews: request != nil)
                            lastSent = now
                            last = here
                        }
                        failures = 0
                    } else if last != nil, owner.currentID == nil || owner.current?.isPrivateTab == true {
                        try await api.leave(clientID: ui.clientID, workspace: workspace)
                        last = nil
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    ui.visit.refreshList()
                    ui.update(peers: [], viewers: [], in: owner)
                    if error as? AccountError == .authentication { return }
                    // A new document can be open before its first change reaches the server.
                    // Only a workspace check or the ordered change stream can revoke access.
                    if error as? AccountError == .notFound || error as? AccountError == .rejected(403) {
                        await verifyAccess()
                    }
                    last = nil
                    failures = min(5, failures + 1)
                }
                let interval = ui.peers.isEmpty ? 160 : 80
                let delay: Duration = failures == 0 ? .milliseconds(interval) : .seconds(1 << (failures - 1))
                do { try await Task.sleep(for: delay) } catch { return }
            }
        }
    }

    func receivePresence(_ page: PresencePage, since revision: UInt64, requestedViews: Bool = false) {
        guard let owner, let library else { return }
        // Peer locations remain useful even when a newer grant supersedes the role.
        let current = revision == library.accessRevision
        if current { changeRole(page.role, inherited: page.inherited) }
        let ui = owner.detail.presence
        var viewers: [DocumentViewer]?
        if current {
            viewers = page.viewers
            if requestedViews && viewers == nil { viewers = [] } // Older servers ignore the header.
        } else if requestedViews {
            // A catalog refresh can supersede an otherwise valid response. Check again next heartbeat.
            ui.visit.refreshList()
        }
        ui.update(peers: page.participants, viewers: viewers, in: owner)
        if page.seq != lastSequence, !owner.store.hasPendingWrite, let cursor = try? owner.store.syncCursor() {
            lastSequence = page.seq
            if page.seq > cursor { owner.syncUI.requestChanges() }
        }
    }

    private func changeRole(_ role: CollaborationRole, inherited: Bool?) {
        guard let previous = access, let workspace, let library else { return }
        let grant = CollaborationAccess(role: role, documentID: previous.documentID, inherited: inherited)
        guard grant != previous else {
            // The comment directory can observe a brief downgrade between two editor heartbeats.
            if grant.canEdit, let comments = owner?.syncUI.comments, !comments.canPost {
                comments.refreshMembers()
            }
            return
        }
        apply(grant)
        do { try library.changeAccess(grant, for: workspace) }
        catch { owner?.window?.subtitle = "오프라인 권한을 저장하지 못했습니다. " + error.localizedDescription }
        if previous.isDirectShare != grant.isDirectShare, let app = NSApp.delegate as? WorkspaceApplication,
           app.current === library, app.operation == nil {
            app.refreshExplorer(library, background: true)
        }
    }

    func verifyAccess() async {
        guard let workspace, let library, let owner else { return }
        do {
            let remote = try await library.verifiedWorkspace(workspace)
            guard !Task.isCancelled, self.workspace == workspace, self.library === library else { return }
            if let role = remote.role { changeRole(role, inherited: remote.inherited) }
        } catch AccountError.notFound {
            guard !Task.isCancelled, self.workspace == workspace, self.library === library else { return }
            owner.syncUI.onAccessFailure?(.rejected(404))
        } catch {
            // The sync worker retries network errors and the account session handles expiry.
        }
    }

    func disconnect() {
        connected = false
        lastSequence = nil
        sharing?.close()
        sharing = nil
        guard let polling else { return }
        polling.cancel()
        self.polling = nil
        guard let owner, let workspace, let api = library?.api else { return }
        let id = owner.detail.presence.clientID
        owner.detail.presence.visit.refreshList()
        owner.detail.presence.update(peers: [], viewers: [], in: owner)
        // A failed goodbye is covered by the server lease timeout.
        Task {
            await polling.value
            try? await api.leave(clientID: id, workspace: workspace)
        }
    }

    func reset() {
        disconnect()
        access = nil
        owner = nil
        library = nil
        workspace = nil
    }

    func showSharing() {
        guard let owner, let library, let workspace, let access, let window = owner.window,
              window.attachedSheet == nil else { return }
        guard owner.current?.isPrivateTab != true else { return }
        do { try owner.saveCurrent() }
        catch { owner.showError(error); return }
        let link = owner.currentID.flatMap { document -> DocumentLink? in
            let row = owner.editor?.workspaceRowID
            if access.documentID != nil {
                return library.available.first { $0.id == workspace }?.link(to: document, row: row)
            }
            let key = DocumentLink.key(workspace: workspace, document: document)
            return DocumentLink(document: document, key: key, row: row)
        }
        let panel = SharingPanel(api: library.api, workspace: workspace, name: owner.displayName,
                                 document: owner.activeEntry, access: access, link: link)
        panel.onLeave = { [weak self, weak owner] in
            guard let self, let owner, self.workspace == workspace else { return }
            owner.syncUI.onAccessFailure?(.rejected(404))
        }
        sharing = panel
        panel.present(in: window, colors: owner.detail.presence.memberColors())
    }
}

extension WorkspaceWindow {
    var canEdit: Bool { current?.isPrivateTab == true || (space.access?.canEdit ?? true) }
    var canOrganize: Bool { space.access?.canOrganize ?? true }
    var windowIsActive: Bool { window?.isKeyWindow == true && NSApp.modalWindow == nil }

    @objc func shareWorkspace(_ sender: Any?) { collaboration.showSharing() }
}
