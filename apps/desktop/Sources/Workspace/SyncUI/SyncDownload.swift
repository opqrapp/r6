import Foundation

@MainActor
enum SyncDownload {
    static func save(_ endpoint: SyncEndpoint, to url: URL) async throws {
        try Task.checkCancellation()
        try WorktreeProfile.checkWorkspace(url)
        let files = FileManager.default
        guard !files.fileExists(atPath: url.path) else {
            throw WorkspaceIssue("기존 파일을 덮어쓸 수 없습니다. 다른 이름이나 위치를 선택하세요.")
        }
        guard try await endpoint.exists() else {
            throw WorkspaceIssue("서버에 이 워크스페이스가 없습니다. 주소와 ID를 확인하세요.")
        }
        try Task.checkCancellation()
        let directory: URL
        if let profile = WorktreeProfile.current {
            directory = profile.workspaceDirectory.appending(component: ".download-" + UUID().uuidString)
            try files.createDirectory(at: directory, withIntermediateDirectories: false)
        } else {
            directory = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                      appropriateFor: url, create: true)
        }
        defer { try? files.removeItem(at: directory) }
        let temporary = directory.appendingPathComponent(url.lastPathComponent, isDirectory: true)
        let localID = try await populate(temporary, from: endpoint)
        try Task.checkCancellation()

        // Only the final location may resume automatically when opened.
        let key = SyncKeychain(url: url, localID: localID, binding: endpoint.binding)
        try key.replace(endpoint.credentials) {
            try WorktreeProfile.checkWorkspace(url)
            try files.moveItem(at: temporary, to: url)
        }
    }

    // Close the SQLite handle before moving the complete workspace into place.
    static func populate(_ temporary: URL, from endpoint: SyncEndpoint) async throws -> String {
        let store = try WorkspaceStore(url: temporary, create: true)
        try store.enableSync(server: endpoint.binding.server, workspace: endpoint.binding.workspace, publish: false)
        try await WorkspaceSync(store: store, endpoint: endpoint).synchronize()
        return store.id
    }
}
