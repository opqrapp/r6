import AppKit

extension WorkspaceWindow {
    func closePrivateTab(_ tab: UUID, content: PaneContent) throws {
        let session = content.session
        let target = content.space
        guard let window, window.attachedSheet == nil, !session.privateActionPending,
              content.visibility == .draft, !session.hasMultipleViews,
              panes.contents[tab]?.session === session else { return }
        guard try session.privateStore?.savedDocumentIDs().contains(session.id) == false else {
            target.privateTabUpdates()
            throw PrivateTabSyncError.changed
        }
        try saveSession(session)
        guard content.editor.canFollow, !content.editor.isPreparingImagePaste else { throw SyncFailure.busy }

        let name = duplicateTabTitles()[tab] ?? target.names[session.id] ?? "제목 없음"
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "‘\(name)’ 초안을 삭제하고 닫을까요?"
        alert.informativeText = try target.store.syncBinding() == nil
            ? "이 초안은 이 Mac에서 영구 삭제되며 복원할 수 없습니다."
            : "이 초안은 내 모든 기기에서 영구 삭제되며 복원할 수 없습니다. 오프라인인 기기에는 연결 후 반영됩니다."
        alert.configureDraftDeletion("삭제하고 닫기")

        let revision = session.revision
        let refocus = window.firstResponder === content.editor
        session.privateActionPending = true
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else {
                session.privateActionPending = false
                if refocus, self?.editor === content.editor { self?.window?.makeFirstResponder(content.editor) }
                return
            }
            Task {
                do {
                    guard self.panes.contents[tab]?.session === session, content.visibility == .draft,
                          !session.hasMultipleViews, !session.dirty, session.revision == revision,
                          content.editor.canFollow, !content.editor.isPreparingImagePaste,
                          try session.privateStore?.privateRevision(session.id) == revision else {
                        throw PrivateTabSyncError.changed
                    }
                    try await target.privateSync.close(session.id, force: true, expecting: revision)
                } catch {
                    session.privateActionPending = false
                    self.window?.subtitle = error.localizedDescription
                    return
                }
                session.privateActionPending = false
                target.privateTabUpdates()
            }
        }
    }

    /// Remote completion and explicit close share the same history-free removal path.
    func detachPrivateTab(_ id: UUID) {
        guard let content = panes.contents[id], paneLayout.group(for: id) != nil else { return }
        if finding.tabs?.temporary == id { restoreFindTabs(); return }
        let active = paneLayout.activeTab?.id == id
        var next = paneLayout
        guard next.closeTab(id) else { return }
        if active { window?.makeFirstResponder(nil) }
        content.space.saves.cancel(content.session.id)
        content.space.saves.failures[content.session.id] = nil
        panes.release(id)
        if next.activeTab != nil {
            applyLayout(next, focusEditor: active, replacing: active)
        } else {
            paneLayout = next
            paneView.render(in: self)
            showEmpty("탐색기에서 문서를 선택하세요.")
        }
    }
}

extension PaneWorkspace {
    func privateTabUpdates() {
        do {
            let ordinary = try store.entries()
            if ordinary != entries { publish(ordinary) }
            try reloadPrivateEntries()
            if !draftComments.userID.isEmpty { draftComments.onChange?(.all) }
            for session in sessions where session.isPrivateTab && !session.dirty && !session.privateActionPending {
                let item = privateEntries.first { $0.id == session.id }
                if item == nil && byID[session.id] == nil {
                    for peer in windows {
                        if peer.finding.tabs != nil, peer.paneLayout.tabIDs.contains(where: {
                            peer.panes.contents[$0]?.session === session
                        }) { peer.previewFindHit(nil) }
                        for tab in peer.paneLayout.tabIDs where peer.panes.contents[tab]?.session === session {
                            peer.detachPrivateTab(tab)
                        }
                    }
                } else if item?.revision != session.revision, let (peer, _) = owner(of: session.id) {
                    let next = try peer.document(session.id, in: store, entries: entries, reload: true)
                    try peer.replaceViews(with: next, replacing: session, in: self)
                }
            }
            for peer in windows {
                if peer.space === self { peer.refreshPaneChrome() }
                else {
                    peer.paneView.render(in: peer)
                    if let remoteID { peer.sidebar.setPreview(explorerEntries, for: remoteID) }
                }
            }
            windows.first?.privateTabsChanged(in: self)
            if privateEntries.isEmpty { try store.privateCopy?.clearUnusedPrivateAssets() }
        } catch {
            for peer in windows { peer.window?.subtitle = error.localizedDescription }
        }
    }
}
