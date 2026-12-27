import AppKit

/// The version describes this binary. Only the subscription influences the next update.
final class ReleaseSettings: NSView {
    private let updates: AppUpdates
    private let current: SyncServer?
    private let version: String?
    private let installed = NSTextField.r6Label("")
    let subscription = NSSegmentedControl(labels: ["정식만", "베타 포함"], trackingMode: .selectOne,
                                          target: nil, action: nil)
    let automatic = WorkspaceButton(checkboxWithTitle: "업데이트 자동 설치", target: nil, action: nil)
    let check = WorkspaceButton("업데이트 확인…")
    let status = NSTextField(wrappingLabelWithString: "")
    let server = NSSegmentedControl(labels: ["운영", "베타"], trackingMode: .selectOne, target: nil, action: nil)
    var onChangeServer: ((SyncServer) -> Void)?
    var onCheck: (() -> Void)?

    override var isFlipped: Bool { true }

    init(updates: AppUpdates = .shared, current: SyncServer? = SyncServer.current,
         version: String? = Bundle.main.object(forInfoDictionaryKey: "R6ReleaseVersion") as? String,
         build: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) {
        self.updates = updates
        self.current = current
        if let version, let build {
            self.version = "\(version) (빌드 \(build))"
        } else {
            self.version = nil
        }
        super.init(frame: NSRect(x: 0, y: 0, width: 308, height: 224))

        installed.font = .r6Font(ofSize: 13, weight: .semibold)
        installed.stringValue = self.version.map { "현재 버전  " + $0 } ?? "\(AppChannel.productName) 개발 버전"
        installed.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 19)
        installed.lineBreakMode = .byTruncatingMiddle
        installed.toolTip = installed.stringValue
        addSubview(installed)

        addPicker(subscription, title: "받을 버전", y: 26, action: #selector(changeSubscription))
        automatic.frame = NSRect(x: 0, y: 59, width: 168, height: 30)
        automatic.font = .r6Font()
        automatic.target = self
        automatic.action = #selector(changeAutomatic)
        check.frame = NSRect(x: 172, y: 58, width: 140, height: 30)
        check.target = self
        check.action = #selector(checkNow)
        addSubview(automatic)
        addSubview(check)
        addHelp(status, y: 94)

        let separator = NSBox()
        separator.boxType = .separator
        separator.frame = NSRect(x: 0, y: 139, width: bounds.width, height: 1)
        addSubview(separator)
        addPicker(server, title: "동기화 서버", y: 151, action: #selector(changeServer))
        let help = NSTextField(wrappingLabelWithString: current == nil
            ? "개발 앱은 전용 로컬 서버만 사용합니다."
            : "서버마다 계정과 노트가 분리됩니다. 전환해도 노트는 원래 서버의 작업공간에 남습니다.")
        addHelp(help, y: 185)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: AppSettings.changed, object: nil)
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    private func addPicker(_ picker: NSSegmentedControl, title: String, y: CGFloat, action: Selector) {
        let label = NSTextField.r6Label(title)
        label.frame = NSRect(x: 0, y: y + 5, width: 98, height: 18)
        addSubview(label)
        picker.setAccessibilityLabel(title)
        picker.font = .r6Font()
        picker.segmentDistribution = .fillEqually
        picker.frame = NSRect(x: 102, y: y, width: 206, height: 28)
        picker.target = self
        picker.action = action
        addSubview(picker)
    }

    private func addHelp(_ field: NSTextField, y: CGFloat) {
        field.font = .r6Font(ofSize: 12)
        field.textColor = .secondaryLabelColor
        field.frame = NSRect(x: 0, y: y, width: bounds.width, height: 39)
        addSubview(field)
    }

    @objc private func refresh() {
        server.isEnabled = current != nil && updates.canSwitchServer
        server.selectedSegment = current.map { $0 == .beta ? 1 : 0 } ?? -1
        subscription.isEnabled = version != nil && updates.canChangeChannel
        subscription.selectedSegment = version == nil ? -1 : (updates.includesBeta ? 1 : 0)
        automatic.isEnabled = updates.canInstallAutomatically
        automatic.state = updates.installsAutomatically ? .on : .off
        check.isEnabled = updates.canCheckForUpdates
        if version == nil {
            status.stringValue = "개발 앱에서는 업데이트를 받지 않습니다."
        } else if updates.updatePending {
            status.stringValue = updates.betaUpdatePending
                ? "구독이나 서버를 바꾸려면 업데이트 확인에서 대기 중인 베타를 설치하거나 건너뛰세요."
                : "서버를 바꾸려면 업데이트 확인에서 대기 중인 정식 버전을 설치하거나 건너뛰세요."
        } else if !updates.canSwitchServer {
            status.stringValue = "업데이트 작업이 끝나면 구독과 서버를 변경할 수 있습니다."
        } else if updates.includesBeta {
            status.stringValue = "정식과 베타를 모두 받습니다. 베타에서도 현재 서버와 문서 원본을 그대로 사용합니다."
        } else {
            status.stringValue = "정식 버전만 받습니다. 베타를 구독해도 동기화 서버는 바뀌지 않습니다."
        }
    }

    @objc private func changeSubscription() {
        guard subscription.isEnabled, subscription.selectedSegment >= 0 else { return }
        updates.includesBeta = subscription.selectedSegment == 1
        refresh()
    }

    @objc private func changeAutomatic() {
        updates.installsAutomatically = automatic.state == .on
        refresh()
    }

    @objc private func checkNow() {
        if updates.canCheckForUpdates { onCheck?() }
    }

    @objc private func changeServer() {
        guard let current, server.isEnabled, server.selectedSegment >= 0 else { return }
        let target: SyncServer = server.selectedSegment == 1 ? .beta : .prod
        // The selected server stays active until the user confirms and all windows close.
        refresh()
        if target != current { onChangeServer?(target) }
    }
}
