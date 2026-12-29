import AppKit

extension WorkspaceWindow {
    func closePrivateTab(_ tab: UUID, content: PaneContent, force: Bool = false) throws {
        let session = content.session
        let target = content.space
        guard !session.privateActionPending, session.isPrivateTab,
              !session.hasMultipleViews, panes.contents[tab]?.session === session else { return }
        try saveSession(session)
        guard session.editor.canFollow, !session.editor.isPreparingImagePaste else { throw SyncFailure.busy }
        if try target.store.syncBinding() == nil {
            try target.store.privateTabStore().removePrivateTab(session.id)
            target.privateTabUpdates()
            return
        }
        let revision = session.revision
        session.privateActionPending = true
        Task { [session] in
            defer { session.privateActionPending = false }
            do {
                try await target.privateSync.close(session.id, force: force)
                session.privateActionPending = false
                target.privateTabUpdates()
            } catch PrivateTabSyncError.confirmationRequired {
                guard let (host, id) = target.owner(of: session.id, preferring: self) else { return }
                host.activateTab(id)
                let name = target.names[session.id] ?? "제목 없음"
                let form = PrivateTabForm(editor: content.editor,
                    message: "‘\(name)’을 닫으면 내 모든 기기에서 사라집니다. 연결되지 않은 기기에는 나중에 반영됩니다.")
                form.onDiscard = { [weak session, weak host] in
                    guard let host, let session, let item = host.panes.contents[id], item.session === session else { return }
                    guard !session.dirty, session.revision == revision else {
                        host.window?.subtitle = PrivateTabSyncError.changed.localizedDescription
                        return
                    }
                    do { try host.closePrivateTab(id, content: item, force: true) }
                    catch { host.window?.subtitle = error.localizedDescription }
                }
                form.present()
            } catch {
                window?.subtitle = error.localizedDescription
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
                else { peer.paneView.render(in: peer) }
            }
            windows.first?.privateTabsChanged(in: self)
            if privateEntries.isEmpty { try store.privateCopy?.clearUnusedPrivateAssets() }
        } catch {
            for peer in windows { peer.window?.subtitle = error.localizedDescription }
        }
    }
}
