import Foundation

enum AppChannel: String, CaseIterable, Sendable {
    case dev, beta, prod

    static let productName = Bundle.main.object(forInfoDictionaryKey: "R6ProductName") as? String ?? "파도파도"

    static let current: AppChannel = {
        // Command-line tests run outside an app bundle.
        guard let id = Bundle.main.bundleIdentifier else { return .dev }
        if WorktreeProfile.current != nil { return .dev }
        guard let channel = allCases.first(where: { $0.bundleIdentifier == id }) else {
            preconditionFailure("알 수 없는 \(productName) 앱 식별자입니다. \(id)")
        }
        return channel
    }()

    var bundleIdentifier: String { "com.opqrapp.r6." + rawValue }

    var name: String {
        switch self {
        case .dev: WorktreeProfile.current?.name ?? (Self.productName + " Dev")
        case .beta: Self.productName + " Beta"
        case .prod: Self.productName
        }
    }

    var server: String {
        if self == .current, let selected = SyncServer.current { return selected.address }
        switch self {
        case .dev:
            if let profile = WorktreeProfile.current { return profile.server?.address ?? "" }
            return "http://127.0.0.1:8787"
        case .beta: return SyncServer.beta.address
        case .prod: return SyncServer.prod.address
        }
    }

    // Bundled apps have exactly one origin. CLI fixtures use a fresh loopback port per server.
    func allows(server: String) -> Bool {
        if let profile = WorktreeProfile.current {
            return self == .dev && profile.server?.address == server
        }
        if self == .dev, Bundle.main.bundleIdentifier == nil {
            let prefix = "http://127.0.0.1:"
            guard let port = UInt16(server.dropFirst(prefix.count)), port > 0 else { return false }
            return server == prefix + String(port)
        }
        return server == self.server
    }
}
