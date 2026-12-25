import AppKit

@MainActor
final class WorkspaceSyncUI: NSObject {
    let button = WorkspaceButton(title: "동기화 설정", target: nil, action: nil)
    private weak var owner: WorkspaceWindow?
    private var worker: WorkspaceSync?
    private var setup: Task<Void, Never>?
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
        if WorktreeProfile.current?.isSync == false {
            button.title = "로컬 전용"
            button.toolTip = "동기화를 시험하려면 이 워크트리에서 ./script/build_and_run.sh --with-sync를 실행하세요."
            button.isEnabled = false
            return
        }
        self.owner = owner
        do {
            binding = try owner.store.syncBinding()
            guard let binding else { return }
            let key = SyncKeychain(store: owner.store, binding: binding)
            paused = UserDefaults.standard.bool(forKey: key.pauseKey)
            if paused { showPause() } else { restore(key, binding: binding) }
        } catch { display(.stopped(error.localizedDescription)) }
    }

    private func restore(_ key: SyncKeychain, binding: SyncBinding) {
        stop()
        display(.checking)
        setup = Task { [weak self] in
            do {
                let credentials = try await Task.detached { try key.read() }.value
                guard !Task.isCancelled, let self else { return }
                guard let credentials else {
                    if WorktreeProfile.current != nil {
                        throw WorkspaceIssue("이 워크스페이스의 서버와 워크트리 전용 서버가 다릅니다.")
                    }
                    throw WorkspaceIssue("이 위치에 연결된 토큰이 없습니다. ‘토큰 설정’에서 인증하세요.")
                }
                run(try SyncEndpoint(server: binding.server, workspace: binding.workspace,
                                     token: credentials.token, vmToken: credentials.vmToken))
            } catch {
                if !Task.isCancelled { self?.display(.stopped(error.localizedDescription)) }
            }
        }
    }

    func stop() {
        setup?.cancel()
        setup = nil
        worker?.stop()
        worker = nil
    }

    private func run(_ endpoint: SyncEndpoint) {
        guard let owner, binding == endpoint.binding else { return }
        let next = WorkspaceSync(store: owner.store, endpoint: endpoint)
        worker = next
        next.onStatus = { [weak self, weak next] status in
            guard let self, let next, worker === next else { return }
            display(status)
        }
        next.canApply = { [weak self, weak next] ids in
            guard let self, let next, worker === next else { return false }
            return self.owner?.canApplyRemote(ids) == true
        }
        next.onApplied = { [weak self, weak next] ids in
            guard let self, let next, worker === next else { return }
            do { try self.owner?.refreshRemote(ids) }
            catch {
                stop()
                display(.stopped("화면을 갱신하지 못했습니다. 워크스페이스를 다시 여세요. " + error.localizedDescription))
            }
        }
        next.start()
    }

    func retry() {
        guard let owner, let binding else { return }
        if let worker, !conflict {
            worker.wake()
            return
        }
        let key = SyncKeychain(store: owner.store, binding: binding)
        UserDefaults.standard.removeObject(forKey: key.pauseKey)
        paused = false
        restore(key, binding: binding)
    }

    func pause() {
        guard let owner, let binding else { return }
        stop()
        let key = SyncKeychain(store: owner.store, binding: binding)
        UserDefaults.standard.set(true, forKey: key.pauseKey)
        paused = true
        showPause()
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
            button.title = "동기화됨"
            button.toolTip = "저장된 변경 사항을 서버와 동기화했습니다."
        case .offline:
            button.title = "오프라인"
            button.toolTip = "로컬에 저장하고 자동으로 다시 연결합니다. 파일 메뉴에서 지금 동기화할 수도 있습니다."
        case .conflict:
            button.title = "동기화 충돌"
            button.contentTintColor = .systemOrange
            button.toolTip = "서버판과 로컬 변경이 겹쳐 동기화를 멈췄습니다. 서버판을 따로 가져와 비교한 뒤 로컬 연결을 해제할 수 있습니다."
        case .stopped(let message):
            button.title = "동기화 중단"
            button.contentTintColor = .systemRed
            button.toolTip = message + " 클릭하여 설정을 확인하세요."
        }
    }

    @objc func configure() {
        guard let owner else { return }
        do {
            guard let binding = try owner.store.syncBinding() else {
                if let endpoint = try SyncDialog.publish(owner.store.id).prompt() {
                    try owner.saveCurrent()
                    verify(endpoint, publish: true)
                }
                return
            }
            switch SyncDialog.settings(binding: binding, message: button.toolTip ?? "", conflict: conflict) {
            case .download:
                (NSApp.delegate as? WorkspaceApplication)?.downloadWorkspace(binding)
            case .replaceToken:
                if let endpoint = try SyncDialog.replaceToken(binding).prompt() {
                    verify(endpoint, publish: false)
                }
            case .detach:
                try detach(binding, from: owner)
            case nil: break
            }
        } catch { owner.showError(error) }
    }

    private func verify(_ endpoint: SyncEndpoint, publish: Bool) {
        stop()
        display(.checking)
        setup = Task { [weak self] in
            do {
                let exists = try await endpoint.exists()
                guard !Task.isCancelled, let self, let owner else { return }
                var target = endpoint
                if publish && exists {
                    guard SyncDialog.confirm("서버에 같은 ID의 워크스페이스가 있습니다",
                        message: "서버의 기존 내용은 그대로 두고 이 워크스페이스를 새 ID로 올릴 수 있습니다.",
                        button: "별도로 올리기") else {
                        button.title = "동기화 설정"
                        button.toolTip = "워크스페이스 동기화 설정"
                        return
                    }
                    target = try SyncEndpoint(server: endpoint.binding.server, workspace: UUID().uuidString,
                                              token: endpoint.credentials.token, vmToken: endpoint.credentials.vmToken)
                }
                try Task.checkCancellation()
                try SyncKeychain.connect(target, to: owner.store, publish: publish)
                binding = target.binding
                paused = false
                run(target)
            } catch {
                guard !Task.isCancelled, let self else { return }
                display(.stopped(error.localizedDescription))
                self.owner?.showError(error)
            }
        }
    }

    private func detach(_ binding: SyncBinding, from owner: WorkspaceWindow) throws {
        let removed = WorktreeProfile.current == nil ? "미전송 작업의 대기 기록과 이 위치의 토큰을" : "미전송 작업의 대기 기록을"
        guard SyncDialog.confirm("동기화 연결을 해제할까요?",
                message: "이 기기의 문서와 첨부는 그대로 남습니다. \(removed) 지웁니다. 서버의 내용은 바뀌지 않습니다.",
                button: "연결 해제") else { return }
        try owner.saveCurrent()
        stop()
        let key = SyncKeychain(store: owner.store, binding: binding)
        try key.replace(nil) { try owner.store.detachSync() }
        UserDefaults.standard.removeObject(forKey: key.pauseKey)
        self.binding = nil
        paused = false
        conflict = false
        button.title = "동기화 설정"
        button.toolTip = "워크스페이스 동기화 설정"
        button.contentTintColor = .secondaryLabelColor
    }
}
