import AppKit

extension WorkspaceApplication {
    func trashWorkspace(_ remote: AccountWorkspace, library: WorkspaceLibrary) async throws {
        let fallback: OpenWorkspace?
        if windows.count == 1, windows.first?.remoteID == remote.id {
            fallback = try await defaultWorkspace(library)
            try requireCurrent(library)
        } else {
            fallback = nil
        }
        let targets = windows.filter { $0.remoteID == remote.id }
        guard targets.allSatisfy({ $0.window?.attachedSheet == nil && $0.prepareToClose() }) else {
            throw WorkspaceIssue("저장 또는 가져오기를 마친 뒤 다시 시도하세요.")
        }
        outgoing.cancel(remoteID: remote.id)
        let leases = try checkCopiesBeforeTrash(remote, library: library, open: targets)
        defer { withExtendedLifetime(leases) {} }

        // The PATCH can wake a waiting pull. Keep these editors quiescent until its result is known.
        let sheets = targets.compactMap { target -> NSWindow? in
            target.syncUI.stop()
            guard let window = target.window else { return nil }
            let label = NSTextField(labelWithString: "휴지통으로 이동 중…")
            let sheet = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 230, height: 68),
                                styleMask: .titled, backing: .buffered, defer: false)
            label.alignment = .center
            label.frame = NSRect(x: 0, y: 24, width: 230, height: 20)
            sheet.contentView?.addSubview(label)
            window.beginSheet(sheet)
            return sheet
        }
        do {
            try await library.moveToTrash(remote)
            try requireCurrent(library)
        } catch {
            for sheet in sheets { sheet.sheetParent?.endSheet(sheet) }
            if current === library {
                for target in targets where windows.contains(where: { $0 === target }) {
                    try authorize(target, library: library)
                }
            }
            throw error
        }
        for sheet in sheets { sheet.sheetParent?.endSheet(sheet) }
        if let fallback, let target = targets.first {
            do {
                try replace(target, with: fallback, entry: nil, library: library)
                return
            } catch {
                // Never leave a trashed workspace editable, even if the default document is unreadable.
                target.close()
                try present(fallback, library: library)
                return
            }
        }
        for target in targets { target.close() }
        if windows.isEmpty {
            let opened = try await defaultWorkspace(library)
            try present(opened, library: library)
        }
    }

    // Also check closed comparison copies. Keep their package locks through the server commit.
    func checkCopiesBeforeTrash(_ remote: AccountWorkspace, library: WorkspaceLibrary,
                                open targets: [WorkspaceWindow]) throws -> [WorkspaceLease] {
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
