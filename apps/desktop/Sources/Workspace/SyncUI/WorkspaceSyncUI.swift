import AppKit

@MainActor
final class WorkspaceSyncUI: NSObject {
    private(set) var comments = WorkspaceComments()
    private var primary: WorkspaceSyncUI { owner?.panes.primary?.syncUI ?? self }
    let button = WorkspaceStatusButton()
    private weak var owner: WorkspaceWindow?
    private var worker: WorkspaceSync?
    private var endpoint: SyncEndpoint?
    var onFirstSync: (() -> Void)?
    var onAccessFailure: ((SyncFailure) -> Void)?
    private var status: SyncStatus?
    private var conflict: Bool { status == .conflict }
    private(set) var paused = false
    private(set) var binding: SyncBinding?

    override init() {
        super.init()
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
            showStatus(primary.status)
            return
        }
        comments.open(owner.store)
        comments.onChange = { [weak panes = owner.panes] change in
            guard let window = panes?.primary else { return }
            for peer in window.paneWindows { peer.commentUI.commentsChanged(change) }
            if change != .status { window.findContentChanged() }
        }
        paused = false
        binding = nil
        do {
            binding = try owner.store.syncBinding()
            guard let binding else {
                showStatus(nil)
                return
            }
            let key = SyncLocation(store: owner.store, binding: binding)
            paused = UserDefaults.standard.bool(forKey: key.pauseKey)
            if paused { showStatus(nil) } else { display(.checking) }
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
        active.onTransfer = nil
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
        next.onTransfer = {
            guard let owner = current()?.owner else { return }
            for peer in owner.paneWindows { peer.syncUI.button.pulse() }
        }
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
            peer.syncUI.showStatus(nil)
        }
    }

    private func display(_ status: SyncStatus) {
        guard let owner else { return }
        for peer in owner.paneWindows { peer.syncUI.showStatus(status) }
        if status == .synced {
            onFirstSync?()
            onFirstSync = nil
        }
    }

    func refreshName() { showStatus(status) }

    private func showStatus(_ status: SyncStatus?) {
        guard let owner else { return }
        self.status = status
        let name = owner.displayName
        let store = owner.store
        switch status {
        case nil where paused:
            button.show("일시 정지", symbol: "pause.circle", for: store, name: name,
                        help: "이 Mac에만 저장 중입니다. 클릭하여 동기화를 재개하세요.")
        case nil:
            button.show("이 Mac에만 저장됨", symbol: "desktopcomputer", for: store, name: name,
                        help: "이 워크스페이스는 로컬에서 편집합니다.", enabled: false)
        case .checking:
            button.show("동기화 중", symbol: "arrow.triangle.2.circlepath", for: store, name: name,
                        help: "서버와 변경 사항을 확인하고 있습니다.")
        case .pending:
            button.show("동기화 대기", symbol: "icloud.and.arrow.up", for: store, name: name,
                        help: "로컬 변경 사항이나 원격 변경 사항이 반영되기를 기다립니다.")
        case .synced:
            button.show("동기화됨", symbol: "icloud", for: store, name: name,
                        help: "저장된 변경 사항을 서버와 동기화했습니다.")
        case .offline:
            button.show("오프라인", symbol: "icloud.slash", for: store, name: name,
                        help: "로컬에 저장하고 자동으로 다시 연결합니다. 파일 메뉴에서 지금 동기화할 수도 있습니다.")
        case .conflict:
            button.show("동기화 충돌", symbol: "exclamationmark.icloud", for: store, name: name,
                        help: "서버판과 로컬 변경이 겹쳐 동기화를 멈췄습니다. 서버판을 따로 가져와 비교하세요.",
                        warning: .systemOrange)
        case .stopped(let message):
            button.show("동기화 중단", symbol: "xmark.icloud", for: store, name: name,
                        help: message + " 클릭하여 설정을 확인하세요.", warning: .systemRed)
        }
    }

    @objc func configure() {
        guard let owner, let binding, primary.endpoint != nil else { return }
        let alert = NSAlert()
        alert.messageText = owner.displayName + " · " + button.title
        alert.informativeText = button.accessibilityHelp() ?? ""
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
