import AppKit

/// Each process uses one origin, including while an earlier session finishes saving.
enum SyncServer: String, CaseIterable, Sendable {
    case prod, beta

    private static let key = "r6.syncServer"
    static let current = load(for: AppChannel.current, in: .standard)
    static let canChoose = AppChannel.current == .prod

    var title: String { self == .prod ? "운영" : "베타" }

    var address: String {
        switch self {
        case .prod: "https://r6-prod.exe.xyz"
        case .beta: "https://r6-beta.exe.xyz"
        }
    }

    static func load(for channel: AppChannel, in defaults: UserDefaults) -> SyncServer? {
        switch channel {
        case .dev: nil
        case .beta: .beta
        case .prod: defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .prod
        }
    }

    @MainActor
    func switchAlert(from source: SyncServer, forLink: Bool, discardingInvitations: Bool,
                     discardingAgentEdits: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "\(source.title) 서버에서 \(title) 서버로 전환할까요?"
        alert.informativeText = "문서를 저장하고 \(AppChannel.productName)를 다시 엽니다. 서버마다 계정과 워크스페이스가 따로 관리됩니다. "
            + "미전송 변경은 이 Mac에 남고 \(source.title) 서버의 해당 공간을 다시 열면 이어서 전송됩니다."
        if discardingInvitations { alert.informativeText += "\n\n아직 보내지 않은 조직 초대 초안은 사라집니다." }
        if discardingAgentEdits { alert.informativeText += "\n\n저장하지 않은 에이전트 설정 초안은 사라집니다." }
        if forLink { alert.informativeText += "\n\n다시 실행한 뒤 링크를 다시 열어 주세요." }
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "전환하고 다시 열기")
        return alert
    }

    func save(in defaults: UserDefaults) throws {
        defaults.set(rawValue, forKey: Self.key)
        // Another process will read the preference immediately.
        guard defaults.synchronize(), Self.load(for: .prod, in: defaults) == self else {
            throw WorkspaceIssue("서버 선택을 저장할 수 없습니다. \(AppChannel.productName)를 다시 열어 설정을 확인하세요.")
        }
    }

    @MainActor
    func restart() {
        assert(Self.canChoose && self != Self.current)
        do {
            try save(in: .standard)
        } catch {
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            Task { @MainActor in
                if let error {
                    let alert = NSAlert(error: error)
                    alert.informativeText += "\n\n\(AppChannel.productName)를 직접 다시 열어 서버 설정을 확인하세요."
                    alert.runModal()
                }
                NSApp.terminate(nil)
            }
        }
    }
}
