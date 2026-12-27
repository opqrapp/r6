import AppKit

@MainActor
func checkPreviewNameEntry(_ application: WorkspaceApplication, owner: WorkspaceWindow, destination: String) async throws {
    let sidebar = owner.sidebar
    let tree = sidebar.tree
    let original = owner.editor
    guard let home = sidebar.active.choice, let target = visibleExplorerSpace(tree, id: destination),
          let id = owner.currentID else { throw SyncFailure.invalid }

    func begin() throws -> InlineNameEditor {
        let menu = sidebar.contextMenu(row: tree.row(forItem: target))
        let index = menu.indexOfItem(withTitle: "새 폴더…")
        guard index >= 0 else { throw SyncFailure.invalid }
        menu.performActionForItem(at: index)
        guard let draft = sidebar.editing, owner.editor === original, owner.remoteID == home.id,
              application.operation == nil, owner.window?.attachedSheet == nil else {
            throw WorkspaceIssue("이름을 입력하기 전에 다른 워크스페이스로 전환했습니다.")
        }
        return draft
    }

    let cancelled = try begin()
    cancelled.cancel()
    guard sidebar.editing == nil, owner.editor === original else { throw SyncFailure.invalid }
    let draft = try begin()
    draft.field.stringValue = "새 공간의 폴더"
    draft.submit()
    await application.operation?.value
    await application.catalogRefresh?.value
    guard owner.remoteID == destination, sidebar.editing == nil,
          owner.entries.filter({ $0.kind == .folder && $0.name == "새 공간의 폴더" }).count == 1 else {
        throw WorkspaceIssue("확정한 폴더가 대상 워크스페이스에 한 번만 생성되지 않았습니다.")
    }
    if WorktreeProfile.current?.isSync == true {
        owner.syncUI.retry()
        for _ in 0..<200 {
            if try owner.store.pendingSync() == nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard try owner.store.pendingSync() == nil else { throw SyncFailure.invalid }
    }
    owner.panel.onExplorerAction?(.open(home))
    await application.operation?.value
    await application.catalogRefresh?.value
    guard owner.remoteID == home.id, owner.currentID == id,
          !owner.entries.contains(where: { $0.name == "새 공간의 폴더" }) else { throw SyncFailure.invalid }
}
