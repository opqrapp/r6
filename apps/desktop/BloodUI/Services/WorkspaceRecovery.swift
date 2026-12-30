import Foundation

extension WorkspaceCopy {
    @MainActor
    func matches(_ space: OpenWorkspace) -> Bool {
        localID == space.store.id && path == space.store.url.path &&
            remoteID == space.binding.workspace && organizationID == space.binding.account?.organizationID
    }
}

extension WorkspaceAdministration {
    static func recoveryDestination(_ path: String) throws -> URL {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw CocoaError(.fileWriteInvalidFileName) }
        let url = try WorkspaceStore.packageRoot(at: URL(fileURLWithPath: path, isDirectory: true))
        guard url.pathExtension.lowercased() == "r6workspace",
              !url.deletingLastPathComponent().pathComponents.contains(where: {
                  $0.lowercased().hasSuffix(".r6workspace")
              }) else {
            throw WorkspaceIssue("워크스페이스 폴더 밖에 새 .r6workspace 사본을 저장하세요.")
        }
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw WorkspaceIssue("기존 파일을 덮어쓸 수 없습니다. 다른 이름이나 위치를 선택하세요.")
        }
        return url
    }
}

extension DesktopService {
    func recoveryFolder() throws -> Data {
        let store = try requireStore()
        guard let opened, let binding = try store.syncBinding(), binding == opened.binding,
              let account = binding.account, !account.localOnly, account.userID == api?.userID else {
            throw WorkspaceIssue("동기화된 워크스페이스에서 서버판을 가져올 수 있습니다.")
        }
        return Data((WorktreeProfile.current?.workspaceDirectory.path ?? "").utf8)
    }

    func downloadRecovery(_ path: String, library: WorkspaceLibrary, origin: OpenWorkspace) async throws -> PanelResult {
        func checkOrigin() throws {
            try Task.checkCancellation()
            guard phase == .ready, self.library === library, api == library.api, opened?.store === origin.store,
                  try origin.store.syncBinding() == origin.binding, !origin.store.hasPendingWrite,
                  library.copies.contains(where: { $0.matches(origin) }) else {
                throw WorkspaceIssue("작업 공간이 바뀌었거나 저장 중입니다. 다시 시도하세요.")
            }
        }
        try checkOrigin()
        let destination = try WorkspaceAdministration.recoveryDestination(path)
        let remote = try await library.verifiedWorkspace(origin.binding.workspace)
        try checkOrigin()
        guard remote.published, remote.deleted != true, try library.binding(for: remote) == origin.binding else {
            throw AccountError.notFound
        }
        // SyncDownload builds a new package in a temporary directory and moves
        // it only on success. Never reset, rebind or discard the original outbox.
        let copy = try await library.download(remote, to: destination, asRecovery: true)
        try checkOrigin()
        guard copy.binding == origin.binding, copy.store.id != origin.store.id,
              copy.store.url.path == destination.path, background[copy.store.id] == nil,
              library.copies.contains(where: { $0.isRecovery == true && $0.matches(copy) }) else {
            throw WorkspaceStoreError.conflict
        }
        try activate(copy, in: library)
        return PanelResult(rows: [], switched: true)
    }
}
