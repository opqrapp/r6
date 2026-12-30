import Foundation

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

    func save(in defaults: UserDefaults) throws {
        defaults.set(rawValue, forKey: Self.key)
        // Another process will read the preference immediately.
        guard defaults.synchronize(), Self.load(for: .prod, in: defaults) == self else {
            throw WorkspaceIssue("서버 선택을 저장할 수 없습니다. \(AppChannel.productName)를 다시 열어 설정을 확인하세요.")
        }
    }
}
