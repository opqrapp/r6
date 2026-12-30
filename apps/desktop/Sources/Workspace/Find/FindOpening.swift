import AppKit

extension WorkspaceWindow {
    func openFindHit(_ hit: FindHit) {
        navigateFindHit(hit, commit: true)
    }

    func navigateFindHit(_ hit: FindHit, commit: Bool) {
        guard !importing, window?.attachedSheet == nil, !panel.search.input.hasMarkedText(),
              !panes.switching, window?.isExcludedFromWindowsMenu == false else { return }
        finding.opening = nil
        let workspace = hit.item.id.workspaceID
        if workspace != (remoteID ?? store.id) { previewFindHit(nil) }
        let local = finding.application == nil ? openSpaces : [space]
        if let destination = local.first(where: { ($0.remoteID ?? $0.store.id) == workspace }) {
            do {
                if try revealFindHit(hit, in: destination, commit: commit) {
                    if commit { didOpenFindHit() }
                    return
                }
            } catch {
                failFindHit(hit, message: error.localizedDescription)
                return
            }
        }
        guard let app = finding.application, let library = app.current else {
            failFindHit(hit)
            return
        }
        let request = UUID()
        finding.opening = request
        // A queued step must not open a previous result after the user moves on.
        if let operation = app.operation {
            Task { [weak self, weak app] in
                await operation.value
                guard let self, finding.opening == request else { return }
                finding.opening = nil
                guard app?.current === library, panel.isSearching, !panel.search.input.hasMarkedText(),
                      let selected = panel.find.list.selected, hit.isSameOccurrence(as: selected) else { return }
                navigateFindHit(selected, commit: commit)
            }
            return
        }
        app.runOperation { [weak self, weak app] library in
            guard let self, let app, finding.opening == request else { return }
            defer { if finding.opening == request { finding.opening = nil } }
            do {
                let destination = try await app.findDestination(hit, from: self, request: request, library: library)
                try await revealAfterSync(hit, in: destination, app: app, library: library, request: request,
                                          commit: commit)
            } catch {
                guard finding.opening == request else { return }
                if case SyncFailure.authentication = error { throw error }
                if !(error is CancellationError) { failFindHit(hit, message: error.localizedDescription) }
            }
        }
    }

    // Comments stream separately. Retry only while this exact occurrence is still selected.
    private func revealAfterSync(_ hit: FindHit, in destination: PaneWorkspace, app: WorkspaceApplication,
                                 library: WorkspaceLibrary, request: UUID, commit: Bool) async throws {
        for attempt in 0...30 {
            try app.requireOpen(self, library: library)
            guard finding.opening == request, panel.isSearching, !panel.search.input.hasMarkedText(),
                  hit.isSameOccurrence(as: panel.find.list.selected), destination.lease != nil,
                  destination.remoteID == hit.item.id.workspaceID else { return }
            if try revealFindHit(hit, in: destination, commit: commit) {
                if space === destination { try app.authorize(self, library: library) }
                if commit { didOpenFindHit() }
                return
            }
            if finding.opening != request { return }
            if hit.item.isPrivateTab || attempt == 30 || destination.sync.paused || library.offline { break }
            if attempt == 0 {
                try app.authorize(destination, library: library)
                destination.sync.requestChanges()
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw WorkspaceIssue("검색 결과가 바뀌었거나 아직 동기화되지 않았습니다. 다시 찾아 주세요.")
    }

    private func didOpenFindHit() {
        // The editor now owns the caret. Keep the sidebar and any matched comment in place.
        editor?.findRanges = []
        panel.find.recordOpen()
    }

    @discardableResult
    func revealFindHit(_ hit: FindHit, in target: PaneWorkspace? = nil, commit: Bool = true) throws -> Bool {
        let destination = target ?? space
        guard (destination.remoteID ?? destination.store.id) == hit.item.id.workspaceID,
              window?.isExcludedFromWindowsMenu == false, !importing, !panes.switching,
              window?.attachedSheet == nil, editor?.canFollow != false else { return false }
        let id = hit.item.id.documentID
        if hit.item.isPrivateTab {
            guard destination.isPrivateTab(id), destination.byID[id] == nil else { return false }
        } else if destination.byID[id]?.kind != .document { return false }
        let existing = destination.owner(of: id, preferring: self)
        let sameTab = existing?.window === self && existing?.tab == paneLayout.activeTab?.id
        // Keep the preview viewport on success. A stale match must still restore the original viewport.
        let origin = sameTab && commit ? finding.preview : nil
        var opened = false
        defer { if !opened { origin?.restore() } }
        if !sameTab || commit { finding.preview?.restore(scroll: !sameTab) }
        clearFindHighlight(keepPreview: sameTab && !commit)
        var source: PaneContent?
        if let (owner, tab) = existing, owner !== self {
            guard owner.window?.isExcludedFromWindowsMenu == false, !owner.panes.switching,
                  let content = owner.panes.contents[tab], content.editor.canFollow,
                  content.session.editor.canFollow, !owner.panel.search.input.hasMarkedText() else { return false }
            // A click can commit without previewing first. Keep that result beside its search panel.
            let fromPanel = panel.isSearching && hit.isSameOccurrence(as: panel.find.list.selected)
            if commit && !fromPanel {
                restoreFindTabs()
                switch hit.item.id.target {
                case .title: return false
                case .comment:
                    guard try destination.sync.comments.matchingComment(hit) != nil else { return false }
                case .row, .attachment:
                    guard content.editor.matchingFindRow(hit) != nil else { return false }
                }
                owner.finding.opening = nil
                var revealed = false
                defer { if !revealed { owner.previewFindHit(nil) } }
                revealed = try owner.revealFindHit(hit, in: destination)
                return revealed
            }
            source = content
        }
        let selection = commit || panel.search.currentEditor() == nil ? nil : panel.search.input.selectedRange()
        defer {
            if let selection, panel.isSearching, panel.search.currentEditor() == nil,
               window?.makeFirstResponder(panel.search) == true, NSMaxRange(selection) <= panel.search.input.string.utf16.count {
                panel.search.input.setSelectedRange(selection)
            }
        }
        let localTab = existing?.window === self ? existing?.tab : nil
        if let tab = localTab {
            guard let content = panes.contents[tab], content.editor.canFollow,
                  content.session.editor.canFollow else { return false }
        }
        let request = finding.opening
        try showFindTab(id, in: destination, existing: localTab, copying: source)
        guard request == finding.opening, try highlightFindHit(hit, commit: commit) else { return false }
        if commit {
            if !hit.item.isPrivateTab { detail.presence.interact() }
            window?.makeKeyAndOrderFront(nil)
            window?.makeFirstResponder(editor)
        }
        editor?.revealFindMatch()
        opened = true
        return true
    }
}

extension WorkspaceApplication {
    fileprivate func findDestination(_ hit: FindHit, from owner: WorkspaceWindow, request: UUID,
                                     library: WorkspaceLibrary) async throws -> PaneWorkspace {
        try requireCurrent(library)
        let id = hit.item.id.workspaceID
        guard let choice = library.choices.first(where: { $0.id == id }) else { throw AccountError.notFound }
        func checkRequest() throws {
            try requireOpen(owner, library: library)
            guard owner.finding.opening == request, !owner.panel.search.input.hasMarkedText(),
                  owner.panel.isSearching, hit.isSameOccurrence(as: owner.panel.find.list.selected) else { throw CancellationError() }
            _ = try library.currentChoice(choice)
        }
        try checkRequest()
        let destination = try await documentSpace(choice, library: library)
        try checkRequest()
        if destination !== owner.space && !destination.windows.isEmpty && !library.offline {
            do { _ = try await library.verifiedWorkspace(id) }
            catch AccountError.notFound {
                revoke(destination)
                throw AccountError.notFound
            }
            try checkRequest()
        }
        let document = hit.item.id.documentID
        if hit.item.isPrivateTab {
            guard destination.byID[document] == nil else { throw PrivateTabSyncError.changed }
            if !library.offline, !destination.sync.paused, let binding = destination.sync.binding {
                let endpoint = try SyncEndpoint(api: library.api, binding: binding, accessChecks: library.workspaceChecks)
                try await destination.privateSync.fetch(document, endpoint: endpoint, revision: hit.item.privateRevision)
            }
            guard destination.isPrivateTab(document) else { throw PrivateTabSyncError.changed }
        } else {
            try await ensureDocument(document, in: destination, library: library)
        }
        try checkRequest()
        return destination
    }
}
