import AppKit

/// Each step is based on the last committed layout. Only the extra tab belongs to find.
@MainActor
struct FindTabPreview {
    let origin: PaneLayout
    let space: PaneWorkspace
    let temporary: UUID?
}

extension WorkspaceWindow {
    private func canReleaseFindTab(_ tab: UUID) -> Bool {
        guard let session = panes.contents[tab]?.session else { return false }
        return !session.dirty || session.hasMultipleViews
    }

    func showFindTab(_ documentID: String, in destination: PaneWorkspace, existing: UUID?,
                     copying source: PaneContent? = nil) throws {
        if let existing, existing == paneLayout.activeTab?.id { return }
        let origin = finding.tabs?.origin ?? paneLayout
        let previous = finding.tabs?.temporary
        if let previous, !canReleaseFindTab(previous) { throw SyncFailure.busy }
        var layout = origin
        var temporary: UUID?
        if let existing {
            guard layout.selectTab(existing) else { throw SyncFailure.busy }
        } else {
            let tab = UUID()
            // A pre-existing explorer preview must still be there after Escape.
            guard layout.newTab(tab, preview: layout.previewTabID == nil) else {
                throw WorkspaceIssue("탭을 닫은 뒤 문서를 다시 열어 주세요.")
            }
            // For a detached tab, share its live document but never move its editor or selection.
            let session = try source?.session ?? document(documentID, in: destination.store, entries: destination.entries)
            try destination.sync.prepare()
            let content = try PaneContent(session, space: destination, copying: source)
            attach(content, at: tab)
            temporary = tab
        }
        let preview = FindTabPreview(origin: origin, space: finding.tabs?.space ?? space, temporary: temporary)
        finding.tabs = layout == origin ? nil : preview
        if let previous { panes.release(previous) }
        applyLayout(layout, focusEditor: false, findPreview: true)
        assert(currentID == documentID && space === destination)
    }

    func restoreFindTabs() {
        guard let tabs = finding.tabs else { return }
        // Catalog changes can end a search inside selectWorkspace. Finish attaching the tab first.
        if panes.switching {
            Task { [weak self] in
                guard let self, finding.opening == nil, finding.preview == nil else { return }
                restoreFindTabs()
            }
            return
        }
        finding.tabs = nil
        if let tab = tabs.temporary {
            guard canReleaseFindTab(tab) else { return }
            panes.release(tab)
        }
        if tabs.origin.activeTab == nil {
            paneLayout = tabs.origin
            selectWorkspace(tabs.space)
            reconcileSpaces()
            showEmpty("탭을 이 창의 탭 줄로 끌어오거나 탐색기에서 문서를 여세요.")
        } else {
            applyLayout(tabs.origin, focusEditor: false, findPreview: true)
        }
    }

    func commitFindTab() {
        guard let tab = paneLayout.activeTab?.id else { return }
        let changed = finding.tabs != nil
        finding.tabs = nil
        if changed {
            reconcileSpaces()
            paneHistory.visit(tab)
            if current?.isPrivateTab != true {
                UserDefaults.standard.set(currentID, forKey: "r6.document." + store.id)
            }
        }
        if paneLayout.keepTab(tab) || changed { paneView.render(in: self) }
    }

    // User navigation supersedes the return point, even if a remote read is still pending.
    func leaveFindPreview() {
        finding.opening = nil
        finding.tabs = nil
        clearFindHighlight()
    }

    func refreshFindPreview(_ hit: FindHit) {
        guard finding.opening == nil, !panel.search.input.hasMarkedText() else { return }
        guard finding.invalidatedPreview == hit.id, finding.preview == nil else { return }
        if panel.isSearching {
            guard hit.isSameOccurrence(as: panel.find.list.selected) else { return }
            panel.find.preview()
        } else if currentID == hit.item.id.documentID, (remoteID ?? store.id) == hit.item.id.workspaceID {
            previewFindHit(hit)
        }
    }
}
