import AppKit

extension WorkspaceWindow {
    func connectFileCommands(board: NSPasteboard = .general) {
        sidebar.onTransfer = { [weak self] request, completion in
            guard let self, !importing, window?.attachedSheet == nil else { completion(false); return }
            startWorkspaceTransfer(from: request.source, entries: request.entries, to: request.target,
                                   destination: request.folder, move: request.move, completion: completion)
        }
        sidebar.onFileCommand = { [weak self] request, execute in
            guard let self, canUseFileCommand(request) else { return false }
            guard execute else { return true }
            switch request.command {
            case .cut, .copy:
                captureFiles(request, board: board)
            case .paste:
                pasteFiles(request)
            case .cancel:
                explorerClipboard?.clear()
            }
            return true
        }
    }

    private var explorerClipboard: WorkspaceFileClipboard? {
        if let clipboard = sidebar.pendingClipboard, clipboard.isCurrent { return clipboard }
        guard let clipboard = space.fileClipboard, clipboard.isCurrent else { return nil }
        return clipboard
    }

    private func canUseFileCommand(_ request: SidebarFileRequest) -> Bool {
        guard !importing, window?.attachedSheet == nil else { return false }
        let target = request.space
        if request.command == .cancel { return explorerClipboard != nil }
        guard sidebar.canOrganize(target), target !== sidebar.active || canOrganize else { return false }
        for entry in request.entries {
            guard let item = target.items[entry.id], entry.matchesExplorerItem(item.entry),
                  sidebar.nameEdit?.displays(item) != true else { return false }
            if target === sidebar.active, !entry.matchesExplorerItem(space.draft(entry.id) ?? space.byID[entry.id]) {
                return false
            }
        }
        if request.command != .paste {
            guard let first = request.entries.first else { return false }
            if request.entries.count == 1, target === sidebar.active,
               first.kind != .folder || request.command == .cut { return true }
            return sidebar.spaces.values.contains { sidebar.canTransfer(from: target, to: $0) }
        }
        guard request.entries.count <= 1, let clipboard = explorerClipboard, !clipboard.reviewing,
              let origin = clipboard.origin(in: sidebar) else { return false }
        if origin === target {
            // The existing in-place operation is single-item only. Never paste a partial selection.
            return target === sidebar.active && space.fileClipboard === clipboard && clipboard.transfer != nil
        }
        return sidebar.canTransfer(from: origin, to: target)
    }

    private func captureFiles(_ request: SidebarFileRequest, board: NSPasteboard) {
        guard let entry = request.entries.first else { return }
        let move = request.command == .cut
        do {
            var local: WorkspaceFileTransfer?
            if request.space === sidebar.active, request.entries.count == 1, entry.kind != .folder || move {
                local = entry.kind == .document
                    ? try prepareDocumentTransfer(entry, move: move)
                    : WorkspaceFileTransfer(source: entry, move: move)
            }
            explorerClipboard?.clear()
            _ = WorkspaceFileClipboard(request, local: local, owner: self, board: board)
        } catch SidebarNameFailure.unavailable(let message) {
            space.cancelFileTransfer(message)
        } catch {
            space.cancelFileTransfer(error.localizedDescription)
        }
    }

    private func pasteFiles(_ request: SidebarFileRequest) {
        guard let clipboard = explorerClipboard, let source = clipboard.origin(in: sidebar),
              !sidebar.resumeEditing() else { return }
        let entry = request.entries.first
        if source === request.space {
            pasteFile(at: entry)
            return
        }
        let folder: WorkspaceEntry?
        if let id = WorkspaceFileTransfer.parent(for: entry) {
            guard let item = request.space.items[id], item.entry.kind == .folder else {
                sidebar.fileStatus.notice("붙여넣을 폴더를 다시 선택해 주세요.")
                return
            }
            folder = item.entry
        } else {
            folder = nil
        }
        let transfer = SidebarTransfer(source: source, entries: clipboard.entries, target: request.space,
                                       folder: folder, move: clipboard.move)
        clipboard.reviewing = true
        sidebar.transfer(transfer) { success in
            clipboard.reviewing = false
            if success && clipboard.move { clipboard.clear() }
        }
    }

    private func pasteFile(at destination: WorkspaceEntry?) {
        guard let clipboard = space.fileClipboard, let transfer = clipboard.transfer else { return }
        let parent = WorkspaceFileTransfer.parent(for: destination)
        if transfer.move && transfer.source.parent == parent {
            space.cancelFileTransfer("이미 이 폴더에 있는 항목입니다.")
            return
        }
        do {
            guard space.fileClipboard === clipboard, clipboard.isCurrent else {
                throw SidebarNameFailure.unavailable("클립보드가 변경되었습니다. 항목을 다시 선택해 주세요.")
            }
            let id = try pasteExplorerItem(transfer, to: destination)
            // A failed refresh must not make a successful move repeatable.
            if transfer.move { clipboard.clear() }
            try refresh(selectID: id)
            window?.makeFirstResponder(sidebar.tree)
            let name = sidebar.selection?.name ?? transfer.source.name
            sidebar.fileStatus.notice(name + (transfer.move ? " · 이동 완료" : " · 복사 완료"))
        } catch SidebarNameFailure.unavailable(let message) {
            sidebar.fileStatus.notice(message)
        } catch {
            sidebar.fileStatus.notice(error.localizedDescription)
        }
    }
}
