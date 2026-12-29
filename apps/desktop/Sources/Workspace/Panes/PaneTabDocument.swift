import AppKit

extension WorkspaceWindow {
    private func tabWorkspace(_ pane: UUID) -> PaneWorkspace? {
        guard let tab = paneLayout.group(pane)?.active else { return nil }
        return panes.contents[tab]?.space
    }

    func tabDocumentLabel(in pane: UUID) -> String {
        guard let target = tabWorkspace(pane) else { return "새 탭" }
        if finding.application != nil { return "새 탭 · 개인 기본 워크스페이스의 초안 폴더에 저장합니다." }
        return "새 탭 · " + target.name + " · 저장 전에는 나만 볼 수 있습니다."
    }

    func createTabDocument(in pane: UUID) {
        guard !importing, window?.attachedSheet == nil, !panes.switching,
              let source = paneLayout.group(pane)?.active, let target = tabWorkspace(pane) else { return }
        guard paneLayout.tabs.count < PaneLayout.tabLimit else {
            window?.subtitle = "탭을 닫은 뒤 새 문서를 만들어 주세요."
            return
        }
        finding.opening = nil
        guard let app = finding.application else {
            guard panel.explorerLibrary == nil else { return }
            do { try addPrivateTab(in: target, pane: pane) }
            catch { window?.subtitle = "새 탭을 열지 못했습니다. " + error.localizedDescription }
            return
        }
        guard let account = app.current, panel.explorerLibrary === account else { return }
        let active = paneLayout.activeTab?.id
        app.runOperation(completion: { [weak self] error in
            if let error, !(error is CancellationError) {
                self?.window?.subtitle = "새 탭을 열지 못했습니다. " + error.localizedDescription
            }
        }) { [weak self] library in
            guard let self, library === account else { throw CancellationError() }
            try app.requireOpen(self, library: library)
            let destination = try await app.personalDraftSpace(library)
            try app.requireOpen(self, library: library)
            guard !panes.switching, panel.explorerLibrary === library, paneLayout.activeTab?.id == active,
                  paneLayout.group(pane)?.active == source else { throw CancellationError() }
            try addPrivateTab(in: destination, pane: pane)
            try app.authorize(self, library: library)
            app.updateExplorers(library)
        }
    }

    private func addPrivateTab(in target: PaneWorkspace, pane: UUID) throws {
        guard paneLayout.tabs.count < PaneLayout.tabLimit else { throw WorkspaceIssue("탭을 먼저 닫아 주세요.") }
        try saveCurrent()
        try target.sync.prepare()
        let added = try target.store.newPrivateTab()
        do {
            try target.reloadPrivateEntries()
            try openDocument(added.id, in: target, reveal: true, inPane: pane)
        } catch {
            target.privateTabUpdates()
            throw WorkspaceIssue("‘\(added.name)’ 초안은 저장되었습니다. " + error.localizedDescription)
        }
        target.privateSync.wake()
        assert(current?.isPrivateTab == true && currentID == added.id && paneLayout.activePane == pane)
        if let editor, window?.firstResponder !== editor { window?.makeFirstResponder(editor) }
        window?.subtitle = ""
    }
}

private extension WorkspaceApplication {
    func personalDraftSpace(_ library: WorkspaceLibrary) async throws -> PaneWorkspace {
        let space: PaneWorkspace
        if let choice = library.personalDefault, let copy = choice.copy,
           openSpaces.contains(where: { $0.store.url.path == copy.path }) {
            space = try await documentSpace(choice, library: library)
        } else {
            let opened = try await defaultWorkspace(library)
            try requireCurrent(library)
            space = try documentSpace(opened, library: library)
        }
        guard let choice = library.personalDefault, let copy = choice.copy,
              copy.localID == space.store.id, copy.path == space.store.url.path,
              choice.id == space.remoteID, copy.remoteID == choice.id, space.lease != nil,
              let binding = try WorkspaceStore.readBinding(space.store.db),
              binding.workspace == choice.id, binding.server == library.api.server,
              binding.account?.userID == library.api.userID, binding.account?.organizationID == choice.organizationID,
              binding.account?.localOnly == (WorktreeProfile.current?.isSync == false),
              binding.account?.documentID == nil, space.access == nil || space.access?.role == .owner else {
            throw AccountError.notFound
        }
        if copy.isDefault != true { try space.store.prepareDraftFolder() }
        return space
    }
}
