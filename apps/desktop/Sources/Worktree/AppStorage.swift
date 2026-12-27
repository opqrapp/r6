import Darwin
import Foundation

/// The bundle ID owns one support directory, even when the same channel has several worktrees.
struct AppStorage: Sendable {
    enum Area: String { case workspaces = "Workspaces", outlines = "Outlines" }

    static let current = AppStorage()
    private let support: URL
    private let id: String

    init(applicationSupport: URL = .applicationSupportDirectory,
         id: String = Bundle.main.bundleIdentifier ?? AppChannel.dev.bundleIdentifier) {
        support = applicationSupport.resolvingSymlinksInPath()
        self.id = id
    }

    func directory(_ area: Area? = nil) throws -> URL {
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let root = try Self.prepare(support.appending(component: id, directoryHint: .isDirectory))
        guard let area else { return root }
        return try Self.prepare(root.appending(component: area.rawValue, directoryHint: .isDirectory))
    }

    // Check each component before creating its children. Never follow a redirected support root.
    static func prepare(_ directory: URL) throws -> URL {
        let files = FileManager.default
        let parent = directory.deletingLastPathComponent()
        guard parent.resolvingSymlinksInPath().path == parent.path else {
            throw WorkspaceIssue("다른 위치로 연결된 폴더를 사용할 수 없습니다. " + parent.path)
        }
        if !files.fileExists(atPath: directory.path) {
            try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
        }
        guard try files.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw WorkspaceIssue("앱 전용 폴더가 올바르지 않습니다. " + directory.path)
        }
        return directory
    }

    @discardableResult
    func check(_ url: URL, in area: Area) throws -> Bool {
        guard url.isFileURL, !url.lastPathComponent.isEmpty, !url.path.utf8.contains(0) else {
            throw WorkspaceIssue("올바른 파일 위치를 선택하세요.")
        }
        // A destination may not yet exist. Resolve its parent separately before creating anything.
        let parent = url.deletingLastPathComponent()
        let physical = parent.resolvingSymlinksInPath().appending(component: url.lastPathComponent)
        let path = url.standardizedFileURL.pathComponents
        let resolved = physical.pathComponents
        let owned = try owns(resolved, in: area)
        if path != resolved {
            let original = try owns(path, in: area)
            guard !original || owned else { throw WorkspaceIssue("전용 폴더 밖으로 연결된 경로입니다.") }
        }
        if !owned, area == .workspaces, WorktreeProfile.mode(for: id) != nil {
            throw WorkspaceIssue("이 개발 앱에서는 전용 폴더의 워크스페이스만 열거나 만들 수 있습니다.")
        }
        try Self.rejectLinks(url)
        return owned
    }

    static func rejectLinks(_ url: URL) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let type = info.st_mode & S_IFMT
        if type == S_IFLNK || (type == S_IFREG && info.st_nlink != 1) {
            throw WorkspaceIssue("파일 링크 대신 독립된 사본을 선택하세요.")
        }
    }

    private func owns(_ path: [String], in area: Area) throws -> Bool {
        let base = support.pathComponents
        guard path.starts(with: base, by: { $0.caseInsensitiveCompare($1) == .orderedSame }) else { return false }
        let relative = path.dropFirst(base.count)
        guard let owner = relative.first?.lowercased(),
              AppChannel.allCases.contains(where: { $0.bundleIdentifier == owner }) ||
              WorktreeProfile.mode(for: owner) != nil else { return false }
        // Older versions kept a standalone package directly under the channel root.
        let legacy = area == .workspaces && relative.count == 2 && WorktreeProfile.mode(for: id) == nil &&
            relative.last?.lowercased().hasSuffix(".r6workspace") == true
        let inside = relative.count >= 3 && relative.dropFirst().first == area.rawValue
        guard owner == id.lowercased(), inside || legacy else {
            throw WorkspaceIssue("이 파일은 해당 버전의 \(AppChannel.productName)에서 열어 주세요.")
        }
        return true
    }
}
