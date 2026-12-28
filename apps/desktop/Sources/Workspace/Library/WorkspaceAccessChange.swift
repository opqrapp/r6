import AppKit

extension WorkspaceApplication {
    // A change of access can wake a waiting pull before the request returns.
    // Only suspend editors whose current sync stream will disappear.
    func endingAccess(to remotes: [AccountWorkspace], in library: WorkspaceLibrary, progress: String,
                      commit: () async throws -> Void) async throws -> [WorkspaceWindow] {
        let ids = Set(remotes.map(\.id))
        let targets = windows.filter { $0.containsWorkspace(in: ids) }
        let affected = openSpaces.filter { $0.remoteID.map(ids.contains) == true }
        guard targets.allSatisfy({ $0.window?.attachedSheet == nil && $0.prepareToClose() }) else {
            throw WorkspaceIssue("저장 또는 가져오기를 마친 뒤 다시 시도하세요.")
        }
        let leases = try remotes.flatMap { remote in
            outgoing.cancel(remoteID: remote.id)
            let open = affected.filter { $0.remoteID == remote.id }
            return try checkUploadedCopies(remote, library: library, open: open)
        }
        defer { withExtendedLifetime(leases) {} }

        for space in affected { space.sync.stop() }
        let sheets = targets.compactMap { target -> NSWindow? in
            guard let window = target.window else { return nil }
            let label = NSTextField.r6Label(progress)
            let sheet = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 230, height: 68),
                                styleMask: .titled, backing: .buffered, defer: false)
            label.alignment = .center
            label.frame = NSRect(x: 0, y: 24, width: 230, height: 20)
            sheet.contentView?.addSubview(label)
            window.beginSheet(sheet)
            return sheet
        }
        do {
            try await commit()
            try requireCurrent(library)
        } catch {
            for sheet in sheets { sheet.sheetParent?.endSheet(sheet) }
            if current === library {
                for target in affected where !target.windows.isEmpty {
                    try authorize(target, library: library)
                }
            }
            throw error
        }
        for sheet in sheets { sheet.sheetParent?.endSheet(sheet) }
        return targets.filter { !$0.removeWorkspaceTabs(ids) }
    }

    // Also check closed comparison copies. Keep their package locks through the server commit.
    private func checkUploadedCopies(_ remote: AccountWorkspace, library: WorkspaceLibrary,
                                     open targets: [PaneWorkspace]) throws -> [WorkspaceLease] {
        var leases: [WorkspaceLease] = []
        for target in targets {
            try requireUploaded(target.store)
        }
        let openPaths = Set(targets.map { $0.store.url.path })
        for copy in library.copies where copy.remoteID == remote.id && !openPaths.contains(copy.path) {
            leases.append(try WorkspaceLease(url: copy.url))
            let store = try WorkspaceStore(url: copy.url, create: false)
            guard store.id == copy.localID,
                  try WorkspaceStore.readBinding(store.db) == library.binding(for: remote) else {
                throw WorkspaceStoreError.conflict
            }
            try requireUploaded(store)
        }
        return leases
    }

    private func requireUploaded(_ store: WorkspaceStore) throws {
        guard try store.pendingSync() == nil, try CommentStore(store).pending() == nil else {
            throw WorkspaceIssue("‘\(store.url.lastPathComponent)’에 미전송 변경이 있습니다. 동기화 후 다시 시도하세요.")
        }
    }
}
