import AppKit

extension WorkspaceWindow {
    // The first match and subsequent arrow keys follow the same selection.
    // Keep previews in the current document reversible until Return.
    func followFindHit(_ hit: FindHit) {
        let id = hit.item.id
        switch id.target {
        case .comment:
            // Only a click or Return should replace Find and mark a conversation read.
            previewFindHit(hit)
        case .row, .attachment:
            if id.workspaceID == (remoteID ?? store.id), id.documentID == currentID {
                previewFindHit(hit)
            } else {
                openFindHit(hit, following: true)
            }
        }
    }

    func matchingComment(_ hit: FindHit) throws -> CommentThread? {
        guard case .comment(let thread, let message) = hit.item.id.target,
              let current = try syncUI.comments.threads(documentID: hit.item.id.documentID, threadID: thread).first,
              current.messages.contains(where: {
                  $0.id == message && !$0.deleted && !$0.detachedEdit && $0.body.utf8.elementsEqual(hit.item.text.utf8)
              }) else { return nil }
        return current
    }

    func openFindHit(_ hit: FindHit, following: Bool = false) {
        guard !importing, window?.attachedSheet == nil else { return }
        finding.opening = nil
        previewFindHit(nil)
        if hit.item.id.workspaceID == (remoteID ?? store.id) {
            do {
                if try revealFindHit(hit) { return }
            } catch {
                showError(error)
                return
            }
        }
        guard let app = finding.application, let library = app.current else {
            window?.subtitle = "검색 결과가 바뀌었습니다. 다시 찾아 주세요."
            return
        }
        let request = UUID()
        finding.opening = request
        // Workspace operations are serialized. Only the most recent selection
        // may resume after a previous open finishes.
        if let operation = app.operation {
            Task { [weak self, weak app] in
                await operation.value
                guard let self, finding.opening == request else { return }
                finding.opening = nil
                guard app?.current === library, panel.isSearching, !panel.search.input.hasMarkedText(),
                      !following || panel.search.currentEditor() != nil,
                      let selected = panel.find.list.selected, selected.id == hit.id else { return }
                openFindHit(selected, following: following)
            }
            return
        }
        app.runOperation { [weak self, weak app] library in
            guard let self, let app, finding.opening == request else { return }
            defer { if finding.opening == request { finding.opening = nil } }
            do {
                let target = try await app.openFoundDocument(hit, from: self, request: request,
                                                             library: library, following: following)
                try await revealAfterSync(hit, in: target, app: app, library: library, request: request,
                                          following: following)
            } catch {
                if finding.opening == request { throw error }
            }
        }
    }

    // Sample the selection immediately before changing documents. The user
    // can still move the caret while another workspace is loading.
    fileprivate var findInputRange: NSRange? {
        panel.search.currentEditor() == nil ? nil : panel.search.input.selectedRange()
    }

    fileprivate func restoreFindInput(_ selection: NSRange?) {
        guard let selection, panel.isSearching, panel.search.currentEditor() == nil,
              window?.makeFirstResponder(panel.search) == true,
              NSMaxRange(selection) <= panel.search.input.string.utf16.count else { return }
        panel.search.input.setSelectedRange(selection)
    }

    // Comments stream separately. Keep the search field active while the
    // selected message or a new row catches up.
    private func revealAfterSync(_ hit: FindHit, in target: WorkspaceWindow, app: WorkspaceApplication,
                                 library: WorkspaceLibrary, request: UUID, following: Bool) async throws {
        let pane = target.paneLayout.activePane
        var original = target.currentID
        target.syncUI.requestChanges()
        for attempt in 0...30 {
            try app.requireCurrent(library)
            guard finding.opening == request, target.currentID == original, target.paneLayout.activePane == pane,
                  target.remoteID == hit.item.id.workspaceID, !panel.search.input.hasMarkedText(),
                  !following || panel.search.currentEditor() != nil,
                  target.window?.isExcludedFromWindowsMenu == false else { return }
            if try target.revealFindHit(hit, activateWindow: !following || target === self) { return }
            original = target.currentID
            if attempt == 30 || target.syncUI.paused || library.offline { break }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw WorkspaceIssue("검색 결과가 바뀌었거나 아직 동기화되지 않았습니다. 다시 찾아 주세요.")
    }

    @discardableResult
    func revealFindHit(_ hit: FindHit, activateWindow: Bool = true) throws -> Bool {
        guard (remoteID ?? store.id) == hit.item.id.workspaceID,
              window?.isExcludedFromWindowsMenu == false, !importing,
              window?.attachedSheet == nil, editor?.canFollow != false else { return false }
        let selection = findInputRange
        defer { restoreFindInput(selection) }
        let id = hit.item.id.documentID
        if id != currentID {
            guard entries.contains(where: { $0.id == id && $0.kind == .document }) else { return false }
            if let pane = paneLayout.activePane { try openInPane(id, at: pane) }
            else { try openDocument(id, reveal: false) }
        }
        detail.presence.interact()
        switch hit.item.id.target {
        case .comment:
            guard let current = try matchingComment(hit) else { return false }
            commentUI.revealMatch(hit, thread: current.id)
        case .row, .attachment:
            guard showRowMatch(hit, commit: true) else { return false }
        }
        if activateWindow {
            window?.makeKeyAndOrderFront(nil)
            window?.makeFirstResponder(editor)
        } else {
            window?.orderFront(nil)
        }
        return true
    }
}

extension WorkspaceApplication {
    fileprivate func openFoundDocument(_ hit: FindHit, from owner: WorkspaceWindow, request: UUID,
                                       library: WorkspaceLibrary, following: Bool) async throws -> WorkspaceWindow {
        try requireCurrent(library)
        let id = hit.item.id.workspaceID
        guard let choice = library.choices.first(where: { $0.id == id }) else { throw AccountError.notFound }
        func checkRequest() throws {
            try requireCurrent(library)
            guard owner.finding.opening == request, !owner.panel.search.input.hasMarkedText(),
                  !following || owner.panel.search.currentEditor() != nil,
                  windows.contains(where: { $0 === owner }),
                  owner.window?.isExcludedFromWindowsMenu == false else { throw CancellationError() }
            _ = try library.currentChoice(choice)
        }
        try checkRequest()
        if let copy = choice.copy {
            outgoing.cancel(path: copy.path)
            if let target = windows.first(where: { $0.store.url.path == copy.path }) {
                if target.window?.isExcludedFromWindowsMenu == true {
                    try await unlock(target, library: library)
                } else if !library.offline && target !== owner {
                    do { _ = try await library.verifiedWorkspace(id) }
                    catch AccountError.notFound {
                        revoke(target)
                        throw AccountError.notFound
                    }
                }
                try checkRequest()
                target.clearFindHighlight()
                return target
            }
        }
        let opened = try await library.openChoice(choice)
        try checkRequest()
        let entry = try opened.store.entries().first { $0.id == hit.item.id.documentID && $0.kind == .document }
        let selection = owner.findInputRange
        defer { owner.restoreFindInput(selection) }
        try replace(owner, with: opened, entry: entry, library: library)
        return owner
    }
}
