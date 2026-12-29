import AppKit

extension WorkspaceWindow {
    func keepDraft(_ session: DocumentSession) throws {
        guard current === session, !session.dirty, !importing, window?.attachedSheet == nil,
              session.editors.allSatisfy({ $0.canFollow && !$0.isPreparingImagePaste }) else {
            throw SyncFailure.busy
        }
        let revision = try store.saveDraft(session.id, revision: session.revision)
        session.recordDraftRevision(revision)
        space.privateTabUpdates()
        space.privateSync.wake()
        detail.status.pulse()
    }

    func beginPrivateSave() {
        guard let session = current, session.isPrivateTab, let editor, !session.privateActionPending,
              !importing, window?.attachedSheet == nil, !editor.hasMarkedText() else { return }
        if let form = session.privateForm {
            if form.editor === editor { form.name.focus(); return }
            form.dismiss()
        }
        if let panel = editor.inlinePanel { panel.focus(); return }
        do {
            try saveSession(session)
            guard let source = session.privateStore else { return }
            let rows = try source.load(session.id).rows
            let initial = rows.lazy.map { WorkspaceStore.pageTitle($0.content) }.first { $0 != "제목 없음" }
            let title = initial ?? space.names[session.id] ?? "제목 없음"
            let destination = pathPrefix(for: space, includeSingle: true) + "최상위"
            let shared = space.sync.binding != nil
            let name = InlineNameEditor(placeholder: "문서 이름", value: title, symbol: "doc.text",
                detail: shared ? "저장하면 워크스페이스 접근 권한이 있는 사람에게 보입니다." : nil,
                actionTitle: shared ? "\(String(space.name.prefix(10)))에 저장" : nil)
            let form = PrivateTabForm(editor: editor, message: destination, name: name)
            name.onSubmit = { [weak form, weak session] title in
                guard let form, let session, let view = form.editor,
                      let owner = view.window?.windowController as? WorkspaceWindow,
                      owner.current === session, owner.editor === view, session.privateForm === form else { return }
                owner.commitPrivateTab(session, form: form, title: title, destination: destination)
            }
            form.present()
            if !canOrganize { name.showError("이 워크스페이스에는 새 문서를 만들 수 없습니다.") }
        } catch { window?.subtitle = error.localizedDescription }
    }

    private func commitPrivateTab(_ session: DocumentSession, form: PrivateTabForm,
                                  title: String, destination: String) {
        let name = form.name
        guard !session.privateActionPending, session.isPrivateTab,
              !importing, window?.attachedSheet == nil else { return }
        let target = space
        do {
            guard canOrganize else { throw AccountError.rejected(403) }
            try WorkspaceStore.validateName(title, parent: nil, in: store.entries())
            try saveSession(session)
            guard session.editors.allSatisfy({ $0.canFollow && !$0.isPreparingImagePaste }) else {
                throw SyncFailure.busy
            }
        } catch { name.showError(error.localizedDescription); name.focus(); return }
        let revision = session.revision
        session.privateActionPending = true
        name.isBusy = true
        Task {
            defer { session.privateActionPending = false }
            do {
                try await target.privateSync.promote(session.id) {
                    guard self.space === target, self.current === session, self.editor === form.editor,
                          session.privateForm === form, !session.dirty, self.canOrganize,
                          self.pathPrefix(for: target, includeSingle: true) + "최상위" == destination else {
                        throw WorkspaceStoreError.conflict
                    }
                    let ids = session.editor.workspace?.privateAssetIDs ?? []
                    let mapping = try target.store.promotePrivateTab(session.id, revision: revision,
                                                                     name: title, tracking: ids)
                    session.acceptPromotion(to: target.store, mapping: mapping)
                }
            } catch {
                if session.isPrivateTab {
                    name.showError(error.localizedDescription)
                    if current === session { name.focus() }
                    return
                }
                window?.subtitle = "문서를 저장했습니다. 개인 탭 정리 대기 · " + error.localizedDescription
            }
            session.privateForm = nil
            target.privateTabUpdates()
            for owner in target.windows {
                owner.setEditingAccess()
                for tab in owner.paneLayout.tabIDs {
                    guard let item = owner.panes.contents[tab], item.session === session else { continue }
                    item.editor.trackSharedEdits = target.sync.binding != nil
                }
                if owner.current === session {
                    owner.detail.presence.didShowDocument()
                    owner.commentUI.showDocument()
                    if owner.editor === form.editor { owner.window?.makeFirstResponder(owner.editor) }
                }
            }
        }
    }
}
