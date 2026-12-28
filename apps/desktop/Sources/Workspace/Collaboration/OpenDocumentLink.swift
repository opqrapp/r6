import AppKit

extension WorkspaceApplication {
    @objc func chooseDocumentLink(_ sender: Any?) {
        guard current != nil else { return }
        // Standalone outline windows have no search sidebar.
        if let owner = windows.first(where: { $0.window === NSApp.mainWindow })
            ?? windows.first(where: { $0.window?.isExcludedFromWindowsMenu == false }) {
            showLinkInput(in: owner)
        } else if windows.isEmpty {
            runOperation { [weak self] library in
                guard let self else { return }
                let opened = try await defaultWorkspace(library)
                try present(opened, library: library)
                if let owner = windows.last { showLinkInput(in: owner) }
            }
        }
    }

    private func showLinkInput(in owner: WorkspaceWindow) {
        owner.window?.makeKeyAndOrderFront(nil)
        owner.editDocumentLink { [weak self] link, completion in
            guard let self else { return }
            openDocumentLink(link, completion: completion)
        }
    }

    func openDocumentLink(_ link: DocumentLink, completion: ((Error?) -> Void)? = nil) {
        if let target = link.server, target != SyncServer.current {
            completion?(WorkspaceIssue("\(target.title) 서버로 전환한 뒤 링크를 다시 열어 주세요."))
            switchServer(to: target, forLink: true)
            return
        }
        runOperation(openingLink: true, completion: completion) { [weak self] library in
            guard let self else { return }
            let choice = try await library.resolve(link)
            try requireCurrent(library)
            // A comparison copy shares a remote ID, but keeps its own tabs and selection.
            let main = windows.first { $0.window === NSApp.mainWindow }
            let owner = main ?? windows.first { $0.window?.isExcludedFromWindowsMenu == false }
            let target: WorkspaceWindow
            if let owner, owner.remoteID != choice.id || owner.store.url.path == choice.copy?.path {
                let space = try await documentSpace(choice, library: library)
                guard space.sync.binding?.account?.userID == library.api.userID else { throw AccountError.notFound }
                try await ensureDocument(link.document, in: space, library: library)
                target = try openTab(link.document, in: space, from: owner, preview: false, library: library)
            } else if let active = openSpaces.first(where: { $0.store.url.path == choice.copy?.path }),
                      let host = active.windows.first {
                target = try openTab(link.document, in: active, from: host, preview: false, library: library)
            } else {
                if let copy = choice.copy { outgoing.cancel(path: copy.path) }
                let opened = try await library.openChoice(choice)
                try present(opened, library: library)
                guard let newWindow = windows.first(where: { $0.store === opened.store }) else {
                    throw AccountError.notFound
                }
                target = newWindow
            }
            guard target.window?.isExcludedFromWindowsMenu == false, target.remoteID == choice.id,
                  target.syncUI.binding?.account?.userID == library.api.userID else { throw AccountError.notFound }
            try await target.visit(link)
        }
    }
}

extension WorkspaceWindow {
    func visit(_ link: DocumentLink) async throws {
        guard !importing, window?.attachedSheet == nil, let workspace = remoteID,
              editor?.canFollow != false else { throw SyncFailure.busy }
        let original = currentID
        let originalStore = store
        syncUI.requestChanges()
        // A newly shared row or document may still be arriving in an existing
        // local copy. Never navigate if the user switched away in that time.
        for attempt in 0...20 {
            await originalStore.waitForPendingWrite()
            try Task.checkCancellation()
            guard store === originalStore, remoteID == workspace, currentID == original,
                  window?.isExcludedFromWindowsMenu == false, !importing,
                  window?.attachedSheet == nil, editor?.canFollow != false else { throw CancellationError() }
            let available = try store.entries().contains { $0.id == link.document && $0.kind == .document }
            if available {
                if let row = link.row {
                    let saved = try store.syncTextPositions(in: link.document, row: row) != nil
                    if saved || (currentID == link.document && detail.presence.rowIndex(row) != nil) { break }
                } else { break }
            }
            guard attempt < 20, !syncUI.paused else {
                throw WorkspaceIssue("이 문서나 행을 찾을 수 없습니다. 동기화 상태와 링크를 확인하세요.")
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        let target = space.owner(of: link.document, preferring: self)?.window ?? self
        guard target.window?.isExcludedFromWindowsMenu == false, !target.importing,
              target.window?.attachedSheet == nil, target.editor?.canFollow != false else { throw SyncFailure.busy }
        try target.openDocument(link.document, in: space, reveal: false)
        target.window?.makeKeyAndOrderFront(nil)
        target.detail.presence.interact()
        if let row = link.row, !target.jumpToSharedRow(row) {
            throw WorkspaceIssue("해당 행이 이동했거나 삭제되었습니다.")
        }
    }

    @discardableResult
    func jumpToSharedRow(_ row: String) -> Bool {
        guard let index = detail.presence.rowIndex(row), let editor, editor.canFollow else { return false }
        detail.presence.interact()
        editor.revealPeer(at: index, offset: 0, center: true)
        guard let line = editor.lines.index(ofRow: index) else { return false }
        editor.isOutlineMode = false
        editor.setSelectedRange(NSRange(location: editor.lines[line].start, length: 0))
        window?.makeFirstResponder(editor)
        return true
    }
}
