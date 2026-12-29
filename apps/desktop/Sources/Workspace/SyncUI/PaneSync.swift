import AppKit

/// A background tab continues syncing with its own store and access grant.
@MainActor
final class PaneSync {
    private unowned let space: PaneWorkspace
    private var windows: [WorkspaceWindow] { space.selectedWindows }
    let comments = WorkspaceComments()
    private(set) var commentThreads = [CommentThread]()
    private var refreshingThreads = false
    private var worker: WorkspaceSync?
    private(set) var endpoint: SyncEndpoint? {
        didSet {
            for peer in windows { peer.panel.settings.refreshSync() }
        }
    }
    private(set) var binding: SyncBinding?
    private(set) var status: SyncStatus?
    private(set) var paused = false
    private var prepared = false
    var running: Bool { worker != nil }
    var onFirstSync: (() -> Void)?
    var onAccessFailure: ((SyncFailure) -> Void)?

    init(space: PaneWorkspace) { self.space = space }

    func prepare() throws {
        guard !prepared else { return }
        binding = try space.store.syncBinding()
        try space.reloadPrivateEntries()
        comments.open(space.store)
        comments.onChange = { [weak space] change in
            guard let space else { return }
            for peer in space.selectedWindows where peer.current?.isPrivateTab != true {
                peer.commentUI.commentsChanged(change)
            }
            guard change != .status else { return }
            space.windows.first?.findContentChanged(in: space)
            space.sync.refreshInactiveThreads()
        }
        if let binding {
            let key = SyncLocation(store: space.store, binding: binding)
            paused = UserDefaults.standard.bool(forKey: key.pauseKey)
            if !paused { status = .checking }
        }
        prepared = true
    }

    func publishThreads(_ threads: [CommentThread]) {
        commentThreads = threads
        for peer in space.windows where peer.space !== space { peer.commentUI.updateTiles() }
    }

    // No selected comment controller reads this stream when every tab is in the background.
    private func refreshInactiveThreads() {
        guard !refreshingThreads else { return }
        refreshingThreads = true
        Task { [weak space] in
            guard let space else { return }
            await space.store.waitForPendingWrite()
            space.sync.refreshingThreads = false
            guard !space.windows.isEmpty,
                  space.selectedWindows.allSatisfy({ $0.current?.isPrivateTab == true }) else { return }
            do { space.sync.publishThreads(try space.sync.comments.threads()) }
            catch {
                space.sync.publishThreads([])
                NSLog("비활성 탭의 댓글을 불러오지 못했습니다. %@", error.localizedDescription)
            }
        }
    }

    func authorize(_ next: SyncEndpoint) throws {
        guard binding == next.binding else { throw SyncFailure.invalid }
        guard endpoint == nil else { return }
        endpoint = next
        if !paused { run(next) }
    }

    func detachPendingWorker() -> WorkspaceSync? {
        guard !paused, status != .conflict, let active = worker else { return nil }
        worker = nil
        stop()
        active.canApply = nil
        active.willApply = nil
        active.onApplied = nil
        active.onTransfer = nil
        active.onAccessFailure = nil
        active.onStatus = nil
        return active
    }

    func stop() {
        space.privateSync.stop()
        for peer in windows { peer.collaboration.disconnect() }
        comments.stop()
        endpoint = nil
        worker?.stop()
        worker = nil
    }

    private func run(_ endpoint: SyncEndpoint) {
        assert(binding == endpoint.binding && worker == nil)
        let next = WorkspaceSync(store: space.store, endpoint: endpoint)
        next.canPush = space.access?.canEdit ?? true
        worker = next
        let current = { [weak self, weak next] () -> PaneSync? in
            guard let self, let next, self.worker === next else { return nil }
            return self
        }
        next.onAccessFailure = { failure in
            guard let sync = current() else { return }
            if case .rejected(403) = failure, let collaboration = sync.windows.first?.collaboration,
               collaboration.access != nil {
                Task { await collaboration.verifyAccess() }
                return
            }
            sync.onAccessFailure?(failure)
        }
        next.onStatus = { current()?.display($0) }
        next.onTransfer = {
            guard let sync = current() else { return }
            for peer in sync.windows { peer.syncUI.button.pulse() }
        }
        next.canApply = { current()?.space.canApplyRemote($0, saving: true) == true }
        var transitions = [String: RemoteEdit]()
        next.willApply = { operation, targets in
            if operation.changes.first?.kind == "removed" {
                try current()?.space.checkTransferDrafts(targets)
                transitions = [:]
                return
            }
            transitions = try current()?.space.captureRemote(operation, targets: targets) ?? [:]
        }
        next.onApplied = { ids, textRow in
            guard let sync = current() else { return }
            defer { transitions.removeAll() }
            for id in transitions.keys { transitions[id]?.single = textRow }
            do { try sync.space.refreshRemote(ids, transitions: transitions) }
            catch {
                sync.stop()
                sync.display(.stopped("화면을 갱신하지 못했습니다. 워크스페이스를 다시 여세요. " + error.localizedDescription))
            }
        }
        next.start()
        space.privateSync.start(endpoint: endpoint)
        for peer in windows { peer.collaboration.start() }
        comments.setCanPost(next.canPush)
        comments.start(endpoint) { [weak next] failure in next?.onAccessFailure?(failure) }
    }

    func setCanPush(_ allowed: Bool) {
        comments.setCanPost(allowed)
        guard let worker, worker.canPush != allowed else { return }
        worker.canPush = allowed
        worker.wake()
    }

    func requestChanges() {
        if status != .conflict { worker?.wake() }
    }

    func retry() {
        guard let binding else { return }
        if let worker, status != .conflict {
            comments.retry()
            space.privateSync.wake()
            worker.wake()
            return
        }
        let key = SyncLocation(store: space.store, binding: binding)
        UserDefaults.standard.removeObject(forKey: key.pauseKey)
        paused = false
        for peer in windows { peer.finding.catalogChanged(in: peer) }
        worker?.stop()
        worker = nil
        if let endpoint { run(endpoint) }
        else { display(.checking) }
    }

    func pause() {
        space.privateSync.stop()
        guard let binding else { return }
        comments.stop()
        worker?.stop()
        worker = nil
        let key = SyncLocation(store: space.store, binding: binding)
        UserDefaults.standard.set(true, forKey: key.pauseKey)
        paused = true
        for peer in windows {
            peer.collaboration.disconnect()
            peer.finding.catalogChanged(in: peer)
        }
        display(nil)
    }

    private func display(_ status: SyncStatus?) {
        self.status = status
        for peer in windows { peer.syncUI.showStatus(status) }
        if status == .synced {
            onFirstSync?()
            onFirstSync = nil
        }
    }
}
