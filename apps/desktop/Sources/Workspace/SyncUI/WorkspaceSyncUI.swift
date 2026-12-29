import AppKit

/// Each window displays the state of its selected tab's stream.
@MainActor
final class WorkspaceSyncUI: NSObject {
    let button = WorkspaceStatusButton(.sync)
    private unowned let owner: WorkspaceWindow
    private var sync: PaneSync { owner.space.sync }
    var comments: WorkspaceComments {
        owner.current?.isPrivateTab == true ? owner.space.draftComments : sync.comments
    }
    var paused: Bool { sync.paused }
    var binding: SyncBinding? { sync.binding }
    var onAccessFailure: ((SyncFailure) -> Void)? {
        get { sync.onAccessFailure }
        set { sync.onAccessFailure = newValue }
    }

    init(owner: WorkspaceWindow) {
        self.owner = owner
        super.init()
        button.target = self
        button.action = #selector(configure)
        button.toolTip = "워크스페이스 동기화 설정"
    }

    func start(in owner: WorkspaceWindow) {
        assert(owner === self.owner)
        owner.panel.settings.dismissPopover()
        do { try sync.prepare() }
        catch { showStatus(.stopped(error.localizedDescription)); return }
        refreshName()
    }

    func authorize(_ next: SyncEndpoint) throws {
        try sync.authorize(next)
        if sync.running { owner.collaboration.start() }
    }

    func stop() { sync.stop() }
    func setCanPush(_ allowed: Bool) { sync.setCanPush(allowed) }
    func requestChanges() { sync.requestChanges() }
    func retry() { sync.retry() }
    func pause() { sync.pause() }
    func refreshName() { showStatus(sync.status) }

    func showStatus(_ status: SyncStatus?) {
        let name = owner.displayName
        let store = owner.store
        switch status {
        case nil where paused:
            button.show("일시 정지", symbol: "pause.circle", for: store, name: name,
                        help: "이 Mac에만 저장 중입니다. 동기화를 재개할 수 있습니다.")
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
                        help: message, warning: .systemRed)
        }
        owner.panel.settings.refreshSync()
    }

    var canConfigure: Bool { binding != nil && sync.endpoint?.binding == binding }

    @objc func configure() {
        guard binding != nil else { return }
        owner.showSettings(nil)
        owner.panel.settings.showSync()
    }
}
