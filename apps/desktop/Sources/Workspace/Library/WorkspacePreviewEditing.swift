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
            let space = try await documentSpace(latest, library: library)
            try requireOpen(owner, library: library)
            guard owner.sidebar.editing === draft, space.remoteID == choice.id,
                  space.access?.canOrganize != false else { throw AccountError.notFound }
            try edit.validate(name, in: space.store)
            if case .document = edit {
                guard owner.paneLayout.tabs.count < PaneLayout.tabLimit else {
                    throw WorkspaceIssue("탭을 닫은 뒤 새 문서를 만들어 주세요.")
                }
                try owner.saveCurrent()
                let added = try space.createExplorerDocument(name: name, parent: edit.parent)
                owner.sidebar.finishEditing(draft)
                do { try openTab(added.id, in: space, from: owner, preview: false, library: library) }
                catch { owner.showError(error) }
                updateExplorers(library)
                return
            }
            let preferred = owner.space === space ? owner : space.selectedWindows.first ?? owner
            let target = try showSpace(space, from: preferred, library: library)
            try requireOpen(target, library: library)
            guard target.remoteID == choice.id, target.panel.activeOrganizationID == choice.organizationID else {
                throw AccountError.notFound
            }
            try target.commitName(edit, name: name) { owner.sidebar.finishEditing(draft) }
            if target !== owner {
                owner.previews.collapse(latest)
                owner.sidebar.setPreview(target.space.explorerEntries, for: choice.id)
                target.window?.makeKeyAndOrderFront(nil)
            }
            updateExplorers(library)
        }
    }
}
