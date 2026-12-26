import AppKit

@MainActor
final class WorkspaceSyncUI: NSObject {
    private(set) var comments = WorkspaceComments()
    private var primary: WorkspaceSyncUI { owner?.panes.primary?.syncUI ?? self }
    let button = WorkspaceButton(title: "동기화 설정", target: nil, action: nil)
    private weak var owner: WorkspaceWindow?
    private var worker: WorkspaceSync?
    private var endpoint: SyncEndpoint?
    var onFirstSync: (() -> Void)?
    var onAccessFailure: ((SyncFailure) -> Void)?
    private var conflict = false
    private(set) var paused = false
    private(set) var binding: SyncBinding?

    override init() {
        super.init()
        button.isBordered = false
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        button.target = self
        button.action = #selector(configure)
        button.toolTip = "워크스페이스 동기화 설정"
    }

    func start(in owner: WorkspaceWindow) {
        self.owner = owner
        comments = WorkspaceComments()
        owner.collaboration.reset()
        onFirstSync = nil
        if primary !== self {
            comments = primary.comments
            binding = primary.binding
            paused = primary.paused
            mirrorButton(primary.button)
            return
        }
        comments.open(owner.store)
        comments.onChange = { [weak panes = owner.panes] change in
            guard let window = panes?.primary else { return }
            for peer in window.paneWindows { peer.commentUI.commentsChanged(change) }
            if change != .status { window.findContentChanged() }
        }
        paused = false
        conflict = false
        binding = nil
        button.isEnabled = true
        do {
            binding = try owner.store.syncBinding()
            guard let binding else {
                button.title = "이 Mac에만 저장됨"
                button.toolTip = "이 워크스페이스는 로컬에서 편집합니다."
                button.isEnabled = false
                return
            }
            let key = SyncLocation(store: owner.store, binding: binding)
            paused = UserDefaults.standard.bool(forKey: key.pauseKey)
            if paused { showPause() } else { display(.checking) }
        } catch { display(.stopped(error.localizedDescription)) }
    }

    func authorize(_ next: SyncEndpoint) throws {
        guard binding == next.binding else { throw SyncFailure.invalid }
        if primary !== self {
            if primary.worker != nil { owner?.collaboration.start() }
            return
        }
        stop()
        endpoint = next
        if !paused { run(next) }
    }

    func detachPendingWorker() -> WorkspaceSync? {
        guard !paused, !conflict, let active = worker else { return nil }
        owner?.collaboration.disconnect()
        comments.stop()
        worker = nil
        endpoint = nil
        active.canApply = nil
        active.willApply = nil
        active.onApplied = nil
        active.onAccessFailure = nil
        active.onStatus = nil
        return active
    }

    // The active worker follows the remaining windows, even during a long poll.
    func handoff(to next: WorkspaceSyncUI) {
        assert(next !== self && next === primary && next.comments === comments)
        owner?.collaboration.disconnect()
        next.worker = worker
        next.endpoint = endpoint
        next.conflict = conflict
        next.onFirstSync = onFirstSync
        if next.onAccessFailure == nil { next.onAccessFailure = onAccessFailure }
        worker = nil
        endpoint = nil
        onFirstSync = nil
    }

    func stop() {
        owner?.collaboration.disconnect()
        guard primary === self else { return }
        comments.stop()
        endpoint = nil
        worker?.stop()
        worker = nil
    }

    private func run(_ endpoint: SyncEndpoint) {
        guard let owner, binding == endpoint.binding else { return }
        let next = WorkspaceSync(store: owner.store, endpoint: endpoint)
        next.canPush = owner.canEdit
        worker = next
        let current = { [weak panes = owner.panes, weak next] () -> WorkspaceSyncUI? in
            guard let ui = panes?.primary?.syncUI, let next, ui.worker === next else { return nil }
            return ui
        }
        next.onAccessFailure = { failure in
            guard let ui = current() else { return }
            if case .rejected(403) = failure, let collaboration = ui.owner?.collaboration,
               collaboration.access != nil {
                Task { await collaboration.verifyAccess() }
                return
            }
            ui.onAccessFailure?(failure)
        }
        next.onStatus = { current()?.display($0) }
        next.canApply = { current()?.owner?.canApplyRemote($0, saving: true) == true }
        var transitions = [String: RemoteEdit]()
        next.willApply = { operation, targets in
            transitions = try current()?.owner?.captureRemote(operation, targets: targets) ?? [:]
        }
        next.onApplied = { ids, textRow in
            guard let ui = current() else { return }
            defer { transitions.removeAll() }
            for id in transitions.keys { transitions[id]?.single = textRow }
            do { try ui.owner?.refreshRemote(ids, transitions: transitions) }
            catch {
                ui.stop()
                ui.display(.stopped("화면을 갱신하지 못했습니다. 워크스페이스를 다시 여세요. " + error.localizedDescription))
            }
        }
        next.start()
        for peer in owner.paneWindows { peer.collaboration.start() }
        comments.setCanPost(owner.canEdit)
        comments.start(endpoint) { [weak next] failure in next?.onAccessFailure?(failure) }
    }

    func setCanPush(_ allowed: Bool) {
        comments.setCanPost(allowed)
        guard let worker = primary.worker, worker.canPush != allowed else { return }
        worker.canPush = allowed
        worker.wake()
    }

    func requestChanges() {
        if !primary.conflict { primary.worker?.wake() }
    }

    func retry() {
        if primary !== self { primary.retry(); return }
        guard let owner, let binding else { return }
        if let worker, !conflict {
            comments.retry()
            worker.wake()
            return
        }
        let key = SyncLocation(store: owner.store, binding: binding)
        UserDefaults.standard.removeObject(forKey: key.pauseKey)
        for peer in owner.paneWindows {
            peer.syncUI.paused = false
            peer.finding.catalogChanged(in: peer)
        }
        if let endpoint { run(endpoint) }
        else { display(.checking) }
    }

    func pause() {
        if primary !== self { primary.pause(); return }
        guard let owner, let binding else { return }
        comments.stop()
        worker?.stop()
        worker = nil
        let key = SyncLocation(store: owner.store, binding: binding)
        UserDefaults.standard.set(true, forKey: key.pauseKey)
        for peer in owner.paneWindows {
            peer.collaboration.disconnect()
            peer.syncUI.paused = true
            peer.finding.catalogChanged(in: peer)
            peer.syncUI.showPause()
        }
    }

    private func showPause() {
        button.title = "일시 정지"
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = "로컬에만 저장 중입니다. 파일 메뉴에서 동기화를 재개하세요."
    }

    private func display(_ status: SyncStatus) {
        conflict = status == .conflict
        button.contentTintColor = .secondaryLabelColor
        switch status {
        case .checking:
            button.title = "동기화 중"
            button.toolTip = "서버와 변경 사항을 확인하고 있습니다."
        case .pending:
            button.title = "동기화 대기"
            button.toolTip = "로컬 변경 사항이나 원격 변경 사항이 반영되기를 기다립니다."
        case .synced:
            onFirstSync?()
            onFirstSync = nil
            button.title = "동기화됨"
            button.toolTip = "저장된 변경 사항을 서버와 동기화했습니다."
        case .offline:
            button.title = "오프라인"
            button.toolTip = "로컬에 저장하고 자동으로 다시 연결합니다. 파일 메뉴에서 지금 동기화할 수도 있습니다."
        case .conflict:
            button.title = "동기화 충돌"
            button.contentTintColor = .systemOrange
            button.toolTip = "서버판과 로컬 변경이 겹쳐 동기화를 멈췄습니다. 서버판을 따로 가져와 비교하세요."
        case .stopped(let message):
            button.title = "동기화 중단"
            button.contentTintColor = .systemRed
            button.toolTip = message + " 클릭하여 설정을 확인하세요."
        }
        if let owner {
            for peer in owner.paneWindows where peer !== owner { peer.syncUI.mirrorButton(button) }
        }
    }

    private func mirrorButton(_ source: WorkspaceButton) {
        button.title = source.title
        button.contentTintColor = source.contentTintColor
        button.toolTip = source.toolTip
        button.isEnabled = source.isEnabled
    }

    @objc func configure() {
        guard let owner, let binding, primary.endpoint != nil else { return }
        let alert = NSAlert()
        alert.messageText = owner.displayName + " · " + button.title
        alert.informativeText = button.toolTip ?? ""
        alert.addButton(withTitle: "닫기")
        alert.addButton(withTitle: paused ? "동기화 재개" : "동기화 일시 정지")
        alert.addButton(withTitle: "서버판 따로 가져오기…")
        switch alert.runModal() {
        case .alertSecondButtonReturn: if paused { retry() } else { pause() }
        case .alertThirdButtonReturn:
            (NSApp.delegate as? WorkspaceApplication)?.downloadWorkspace(binding)
        default: break
        }
    }
}
