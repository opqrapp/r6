import Foundation

/// A linked checkout has two independent app bundles. Its identity must survive
/// launching from Finder, without any shell environment or working directory.
struct WorktreeProfile: Sendable {
    enum Mode { case local, sync }

    static let startup = Result { () throws -> WorktreeProfile? in
        let bundle = Bundle.main
        guard let id = bundle.bundleIdentifier else { return nil } // Command-line checks.
        if AppChannel.allCases.contains(where: { $0.bundleIdentifier == id }) { return nil }
        guard let mode = mode(for: id),
              let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, !name.isEmpty else {
            throw WorkspaceIssue("알 수 없는 \(AppChannel.productName) 앱 식별자입니다. \(id)")
        }
        return try WorktreeProfile(name: name, mode: mode, bundle: bundle.bundleURL)
    }

    static var current: WorktreeProfile? {
        switch startup {
        case .success(let profile): return profile
        case .failure(let error): preconditionFailure(error.localizedDescription)
        }
    }

    static func mode(for id: String) -> Mode? {
        let prefix = AppChannel.dev.bundleIdentifier + "."
        guard id.hasPrefix(prefix) else { return nil }
        let suffix = id.dropFirst(prefix.count)
        let sync = suffix.hasSuffix(".sync")
        let identifier = sync ? suffix.dropLast(".sync".count) : suffix
        guard identifier.count == 36, UUID(uuidString: String(identifier)) != nil else { return nil }
        return sync ? .sync : .local
    }

    let name: String
    let workspaceDirectory: URL
    let server: WorktreeSyncServer?
    let isSync: Bool

    private init(name: String, mode: Mode, bundle: URL) throws {
        self.name = name
        workspaceDirectory = try AppStorage.current.directory(.workspaces)
        isSync = mode == .sync
        #if R6_BLOOD_DESKTOP && !R6_RELEASE
        // A local search example owns a fresh unbound package. The real
        // workspace's process already owns the helper and its directory lock.
        if mode == .local && ProcessInfo.processInfo.arguments.contains("--blood-find-example") {
            server = nil
            return
        }
        #endif
        let directory = try Self.applicationDirectory().appending(component: "Server", directoryHint: .isDirectory)
        server = try WorktreeSyncServer(
            executable: bundle.appending(path: "Contents/Helpers/r6-sync-server"),
            directory: AppStorage.prepare(directory), localOnly: !isSync)
    }

    static func applicationDirectory() throws -> URL {
        try AppStorage.current.directory()
    }

    static func outlineDirectory() throws -> URL {
        try AppStorage.current.directory(.outlines)
    }

    @discardableResult
    static func checkFile(_ url: URL) throws -> Bool {
        try AppStorage.current.check(url, in: .outlines)
    }

    static func checkWorkspace(_ url: URL) throws {
        try AppStorage.current.check(url, in: .workspaces)
    }
}
