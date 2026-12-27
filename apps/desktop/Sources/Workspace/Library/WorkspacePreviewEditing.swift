import AppKit

extension WorkspaceApplication {
    func commitPreviewEdit(_ edit: EntryNameEdit, name: String, in choice: WorkspaceChoice,
                           from owner: WorkspaceWindow, draft: InlineNameEditor) {
        guard let source = current, owner.panel.explorerLibrary === source else {
            draft.showSubmissionError(SidebarNameFailure.unavailable("워크스페이스를 다시 열어 주세요."))
            return
        }
        draft.isBusy = true
        runOperation(completion: { [weak draft] error in
            if let error { draft?.showSubmissionError(error) }
        }) { [weak self, weak owner, weak draft] library in
            guard let self, let owner, let draft, library === source, owner.sidebar.editing === draft,
                  windows.contains(where: { $0 === owner }), owner.window?.isExcludedFromWindowsMenu == false else {
                throw AccountError.notFound
            }
            let latest = try library.currentChoice(choice)
            guard choice.copy == nil || choice.copy?.localID == latest.copy?.localID,
                  (latest.remote?.access ?? latest.copy?.access)?.canOrganize != false else {
                throw AccountError.rejected(403)
            }
            let target: WorkspaceWindow
            if let copy = latest.copy { outgoing.cancel(path: copy.path) }
            if owner.store.id == latest.copy?.localID {
                target = owner
            } else if let existing = windows.first(where: { $0.store.url.path == latest.copy?.path }) {
                guard existing.window?.isExcludedFromWindowsMenu == false,
                      existing.store.id == latest.copy?.localID else { throw AccountError.notFound }
                target = existing
            } else {
                let opened = try await library.openChoice(latest)
                try requireCurrent(library)
                guard owner.sidebar.editing === draft, opened.binding.workspace == choice.id,
                      opened.binding.account?.organizationID == choice.organizationID else {
                    throw AccountError.notFound
                }
                try edit.validate(name, in: opened.store)
                try replace(owner, with: opened, entry: nil, library: library)
                target = owner
            }
            guard target.remoteID == choice.id, target.panel.activeOrganizationID == choice.organizationID else {
                throw AccountError.notFound
            }
            try target.commitName(edit, name: name) { owner.sidebar.finishEditing(draft) }
            if target !== owner {
                owner.previews.collapse(latest)
                owner.sidebar.setPreview(target.entries, for: choice.id)
                target.window?.makeKeyAndOrderFront(nil)
            }
            updateExplorers(library)
        }
    }
}
