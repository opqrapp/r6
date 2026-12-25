import Foundation

enum AppChannel: String, CaseIterable, Sendable {
    case dev, beta, prod

    static let current: AppChannel = {
        // Command-line tests run outside an app bundle.
        guard let id = Bundle.main.bundleIdentifier else { return .dev }
        if WorktreeProfile.current != nil { return .dev }
        guard let channel = allCases.first(where: { $0.bundleIdentifier == id }) else {
            preconditionFailure("알 수 없는 r6 앱 식별자입니다. \(id)")
        }
        return channel
    }()

    var bundleIdentifier: String { "com.opqrapp.r6." + rawValue }

    var name: String {
        switch self {
        case .dev: WorktreeProfile.current?.name ?? "r6 Dev"
        case .beta: "r6 Beta"
        case .prod: "r6"
        }
    }

    private var vmHost: String? {
        switch self {
        case .dev: nil
        case .beta: "r6-beta.exe.xyz"
        case .prod: "r6-prod.exe.xyz"
        }
    }

    var server: String {
        if self == .dev, let profile = WorktreeProfile.current {
            return profile.server?.address ?? ""
        }
        guard let vmHost else { return "http://127.0.0.1:8787" }
        return "https://" + vmHost
    }

    var requiresVMToken: Bool { vmHost != nil }

    // The URL must already have passed SyncBinding.validated.
    func allows(server: String) -> Bool {
        if let profile = WorktreeProfile.current {
            return self == .dev && profile.server?.address == server
        }
        if requiresVMToken { return server == self.server }
        guard let host = URLComponents(string: server)?.host else { return false }
        let normalized = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return !normalized.isEmpty && !Self.allCases.contains { $0.vmHost == normalized }
    }
}
