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
              let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String, !name.isEmpty else {
            throw WorkspaceIssue("알 수 없는 r6 앱 식별자입니다. \(id)")
        }
        return try WorktreeProfile(id: id, name: name, mode: mode, bundle: bundle.bundleURL)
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
    let credentials: SyncCredentials?
    var isSync: Bool { server != nil }

    private static let support = URL.applicationSupportDirectory.resolvingSymlinksInPath()

    private init(id: String, name: String, mode: Mode, bundle: URL) throws {
        self.name = name
        let root = Self.support.appending(component: id, directoryHint: .isDirectory)
        workspaceDirectory = root.appending(component: "Workspaces", directoryHint: .isDirectory)
        try Self.prepare(root)
        try Self.prepare(workspaceDirectory)
        if mode == .sync {
            let directory = root.appending(component: "Server", directoryHint: .isDirectory)
            try Self.prepare(directory)
            let process = try WorktreeSyncServer(
                executable: bundle.appending(path: "Contents/Helpers/r6-sync-server"), directory: directory)
            server = process
            credentials = try SyncCredentials(token: process.token)
        } else {
            server = nil
            credentials = nil
        }
    }

    private static func prepare(_ directory: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        guard try files.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw WorkspaceIssue("워크트리 전용 폴더가 올바르지 않습니다. " + directory.path)
        }
    }

    // Check the physical parent before creating a package or opening its SQLite database.
    static func checkWorkspace(_ url: URL) throws {
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents
        if let profile = current {
            guard parent.starts(with: profile.workspaceDirectory.pathComponents) else {
                throw WorkspaceIssue("\(profile.name)에서는 전용 폴더의 워크스페이스만 열거나 만들 수 있습니다.\n\(profile.workspaceDirectory.path)")
            }
        } else {
            let base = support.pathComponents
            if parent.starts(with: base), let id = parent.dropFirst(base.count).first,
               mode(for: id.lowercased()) != nil {
                throw WorkspaceIssue("이 워크스페이스는 전용 워크트리에서 열어 주세요.")
            }
        }
    }
}
