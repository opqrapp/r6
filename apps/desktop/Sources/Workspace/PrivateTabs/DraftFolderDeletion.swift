import AppKit

extension NSAlert {
    func configureDraftDeletion(_ title: String) {
        let cancel = addButton(withTitle: "취소")
        addButton(withTitle: title).hasDestructiveAction = true
        cancel.keyEquivalent = "\u{1b}"
        window.defaultButtonCell = cancel.cell as? NSButtonCell
    }
}

struct DraftFolderContents: Equatable {
    let folder: WorkspaceEntry
    let documents: [WorkspaceEntry]
    let ordinaryFolder: WorkspaceEntry?

    var ids: Set<String> { Set(documents.map(\.id)) }

    var deletionSummary: String {
        let drafts = documents.filter(\.isDraft).count
        let saved = documents.count - drafts
        var items = ["폴더"]
        if drafts > 0 { items.append("초안 \(drafts)개") }
        if saved > 0 { items.append("저장한 문서 \(saved)개") }
        return items.joined(separator: ", ")
    }
}

extension WorkspaceStore {
    func draftFolderContents(_ id: String) throws -> DraftFolderContents {
        let ordinary = try entries()
        let drafts = try draftEntries(among: ordinary)
        guard let folder = drafts.first(where: { $0.id == id && $0.kind == .folder }) else {
            throw WorkspaceStoreError.conflict
        }
        return DraftFolderContents(folder: folder, documents: drafts.filter { $0.parent == id },
                                   ordinaryFolder: ordinary.first { $0.id == id })
    }

    func deleteDraftFolder(_ confirmed: DraftFolderContents) throws {
        let personal = try privateTabStore()
        let synced = try syncBinding() != nil
        try personal.db.transaction {
            guard try draftFolderContents(confirmed.folder.id) == confirmed else {
                throw WorkspaceStoreError.conflict
            }
            for document in confirmed.documents {
                if synced { try personal.recordPrivateClose(document.id, action: .close) }
                else { try personal.deletePrivateRows(document.id) }
            }
            try personal.markDraftFolderDeleted(confirmed.folder.id)
        }
    }
}

extension WorkspaceWindow {
    private func pendingDeletion(_ id: String) throws -> DraftFolderContents {
        guard canOrganize, !importing else { throw SyncFailure.busy }
        let children = try store.draftFolderContents(id).ids
        for session in space.sessions where children.contains(session.id) {
            guard session.isPrivateTab, !session.privateActionPending, session.privateForm == nil,
                  session.editors.allSatisfy({ $0.canFollow && !$0.isPreparingImagePaste }),
                  let owner = space.owner(of: session.id) else { throw SyncFailure.busy }
            try owner.window.saveSession(session)
        }
        return try store.draftFolderContents(id)
    }

    func confirmDraftFolderDeletion(_ entry: WorkspaceEntry, changed: Bool = false) throws {
        guard entry.isDraft, entry.kind == .folder, let window, window.attachedSheet == nil else { return }
        let target = space
        let contents = try pendingDeletion(entry.id)
        let location = try store.syncBinding() == nil ? "이 Mac에서" : "내 모든 기기에서"
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "‘\(contents.folder.name)’ 폴더를 삭제할까요?"
        let notice = changed ? "삭제할 항목이 바뀌었습니다. 다시 확인해 주세요.\n" : ""
        alert.informativeText = notice + "\(location) \(contents.deletionSummary)를 영구 삭제합니다. "
            + "삭제하면 복원할 수 없습니다. 다음 초안을 만들면 폴더만 다시 생깁니다."
        if let ordinary = contents.ordinaryFolder {
            alert.informativeText += "\n일반 폴더 ‘\(ordinary.name)’와 그 안의 일반 항목은 그대로 남습니다."
        }
        alert.configureDraftDeletion(contents.documents.isEmpty ? "폴더 삭제" : "폴더 및 문서 삭제")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, self.space === target else { return }
            do {
                guard response == .alertSecondButtonReturn else {
                    try self.refresh(selectID: entry.id)
                    self.window?.makeFirstResponder(self.sidebar.tree)
                    return
                }
                guard try self.pendingDeletion(entry.id) == contents else {
                    return try self.confirmDraftFolderDeletion(entry, changed: true)
                }
                try target.privateSync.requireIdle(contents.ids)
                try target.store.deleteDraftFolder(contents)
                target.privateTabUpdates()
                target.privateSync.wake()
            } catch {
                self.window?.subtitle = error.localizedDescription
            }
        }
    }
}
