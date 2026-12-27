import AppKit

extension DocumentLink {
    @MainActor
    static func prompt() throws -> DocumentLink? {
        let alert = NSAlert()
        alert.messageText = "문서 링크 열기"
        alert.informativeText = "현재 계정에 권한이 있는 문서만 열 수 있습니다."
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        input.font = .r6Font()
        input.placeholderString = "r6에서 복사한 링크 붙여넣기"
        input.setAccessibilityLabel("문서 링크")
        alert.accessoryView = input
        alert.addButton(withTitle: "열기")
        alert.addButton(withTitle: "취소")
        alert.window.initialFirstResponder = input
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let value = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value), let link = DocumentLink(url) else {
            throw WorkspaceIssue("이 앱에서 열 수 없는 링크입니다. 앱과 링크의 채널을 확인하세요.")
        }
        return link
    }
}

extension WorkspaceApplication {
    @objc func chooseDocumentLink(_ sender: Any?) {
        do {
            if let link = try DocumentLink.prompt(), let url = URL(string: link.string) {
                application(NSApp, open: [url])
            }
        } catch { report(error) }
    }

    func openDocumentLink(_ link: DocumentLink) {
        runOperation(openingLink: true) { [weak self] library in
            guard let self else { return }
            let choice = try await library.resolve(link)
            try requireCurrent(library)
            if let copy = choice.copy { outgoing.cancel(path: copy.path) }
            // A comparison copy shares the remote ID, but must keep its own document and selection.
            let destination: WorkspaceStore
            if let target = windows.first(where: { $0.store.url.path == choice.copy?.path }) {
                destination = target.store
                if target.window?.isExcludedFromWindowsMenu == true { try await unlock(target, library: library) }
            } else {
                let opened = try await library.openChoice(choice)
                destination = opened.store
                try present(opened, library: library)
            }
            try requireCurrent(library)
            guard let target = windows.first(where: {
                $0.store === destination && $0.remoteID == choice.id &&
                    $0.window?.isExcludedFromWindowsMenu == false && $0.syncUI.binding?.account?.userID == library.api.userID
            }) else { throw AccountError.notFound }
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
        try openDocument(link.document, reveal: false)
        window?.makeKeyAndOrderFront(nil)
        detail.presence.interact()
        if let row = link.row, !jumpToSharedRow(row) {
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
