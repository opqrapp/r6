import AppKit

extension WorkspaceWindow {
    func connectFileCommands(board: NSPasteboard = .general) {
        sidebar.canFileCommand = { [weak self] command, entry in
            self?.canUseFileCommand(command, entry) == true
        }
        sidebar.onFileCommand = { [weak self] command, entry in
            guard let self, canUseFileCommand(command, entry) else { return }
            switch command {
            case .cut, .copy:
                guard let entry else { return }
                let move = command == .cut
                do {
                    let transfer = entry.kind == .document
                        ? try prepareDocumentTransfer(entry, move: move)
                        : WorkspaceFileTransfer(source: entry, move: move)
                    space.fileClipboard = WorkspaceFileClipboard(transfer, in: space, board: board)
                } catch SidebarNameFailure.unavailable(let message) {
                    space.cancelFileTransfer(message)
                } catch {
                    space.cancelFileTransfer(error.localizedDescription)
                }
            case .paste:
                pasteFile(at: entry)
            case .cancel:
                space.fileClipboard = nil
            }
        }
    }

    private func canUseFileCommand(_ command: SidebarFileCommand, _ entry: WorkspaceEntry?) -> Bool {
        guard canOrganize, sidebar.activeSpaceVisible, !importing, window?.attachedSheet == nil else { return false }
        if let entry, !entry.matchesExplorerItem(space.draft(entry.id) ?? space.byID[entry.id]) { return false }
        switch command {
        case .cut, .copy:
            guard let entry else { return false }
            return entry.kind != .folder || command == .cut
        case .paste, .cancel:
            return space.fileClipboard?.isCurrent == true
        }
    }

    private func pasteFile(at destination: WorkspaceEntry?) {
        guard let clipboard = space.fileClipboard, !sidebar.resumeEditing() else { return }
        let transfer = clipboard.transfer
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
            if transfer.move { space.fileClipboard = nil }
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
