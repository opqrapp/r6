import AppKit

extension PaneWorkspace {
    func checkTransferDrafts(_ ids: Set<String>) throws {
        if windows.contains(where: { $0.commentUI.hasDrafts(workspace: store.id, documents: ids) }) {
            throw WorkspaceIssue("작성 중인 댓글이 있어요. 댓글을 정리한 뒤 다시 시도하세요.")
        }
    }

    func refreshTransferredEntries(_ ids: Set<String>) {
        privateTabUpdates()
        detachTransferredEntries(ids)
    }

    private func detachTransferredEntries(_ ids: Set<String>) {
        let removed = ids.filter { byID[$0] == nil && draft($0) == nil }
        guard !removed.isEmpty else { return }
        for peer in windows {
            peer.closedPanes.removeAll { $0.localID == store.id && removed.contains($0.location.document) }
            func missing(_ id: UUID) -> Bool {
                guard let content = peer.panes.contents[id], content.space === self else { return false }
                return removed.contains(content.session.id) && !content.session.dirty
            }
            if peer.finding.tabs != nil, peer.paneLayout.tabIDs.contains(where: missing) {
                peer.previewFindHit(nil)
            }
            for id in peer.paneLayout.tabIDs where missing(id) { peer.detachRetiredTab(id) }
        }
    }

    func canApplyRemote(_ targets: Set<String>, saving: Bool = false) -> Bool {
        guard NSApp.modalWindow == nil else { return false }
        for owner in windows {
            guard !owner.importing, owner.window?.attachedSheet == nil else { return false }
            guard owner.space === self, let document = owner.currentID, targets.contains(document) else { continue }
            if owner.commentUI.isComposing || (owner.panel.isSearching && owner.panel.search.input.hasMarkedText()) {
                return false
            }
        }
        for session in sessions where !session.isPrivateTab && targets.contains(session.id) {
            guard session.editors.allSatisfy({ $0.canFollow && !$0.isPreparingImagePaste }) else { return false }
            if saving && session.dirty {
                do { try owner(of: session.id)?.window.saveSession(session, commitInput: false) } catch { return false }
            }
            if session.dirty { return false }
        }
        return true
    }

    func refreshRemote(_ targets: Set<String>, transitions: [String: RemoteEdit] = [:]) throws {
        guard canApplyRemote(targets) else { throw SyncFailure.busy }
        let searching = windows.filter { $0.panel.search.currentEditor() != nil }
        defer {
            for owner in searching where owner.panel.isSearching { owner.window?.makeFirstResponder(owner.panel.search) }
        }
        let editingComment = windows.filter { $0.window?.firstResponder === $0.commentUI.panel.composer.input }
        publish(try store.entries())
        try reloadPrivateEntries()
        detachTransferredEntries(targets)
        for peer in windows {
            if peer.space === self { peer.refreshPaneChrome() }
            else {
                peer.paneView.render(in: peer)
                if let remoteID { peer.sidebar.setPreview(explorerEntries, for: remoteID) }
            }
        }
        if selectedWindows.isEmpty { windows.first?.findContentChanged(in: self) }
        if let peer = selectedWindows.first, peer.panes.contents.isEmpty {
            if let first = entries.first(where: { $0.kind == .document && targets.contains($0.id) }) {
                try peer.openDocument(first.id, preview: true)
            }
            return
        }
        for session in sessions where !session.isPrivateTab && targets.contains(session.id) {
            guard let revision = entries.first(where: { $0.id == session.id })?.revision,
                  revision != session.revision else { continue }
            if let edit = transitions[session.id] {
                let active = windows.filter { $0.current === session }
                for owner in active { owner.invalidateFindPreview() }
                let previous = session.editor.workspace
                try session.receive(edit, from: store, revision: revision)
                for owner in active {
                    if let editor = owner.editor { owner.commentUI.panel.refreshQuotes(in: editor) }
                    if session.editor.workspace !== previous { owner.detail.presence.didShowDocument() }
                    else { owner.detail.presence.committed() }
                }
            } else {
                // A transfer invalidates undo targets in every view of the old document.
                guard let (window, _) = owner(of: session.id) else { continue }
                let next = try window.document(session.id, in: store, entries: entries, reload: true)
                try window.replaceViews(with: next, in: self)
            }
        }
        for owner in selectedWindows { owner.updateNavigation() }
        for owner in editingComment where !owner.commentUI.panel.composer.isHiddenOrHasHiddenAncestor {
            owner.window?.makeFirstResponder(owner.commentUI.panel.composer.input)
        }
    }
}

extension WorkspaceWindow {
    func canApplyRemote(_ targets: Set<String>, saving: Bool = false) -> Bool {
        space.canApplyRemote(targets, saving: saving)
    }

    func refreshRemote(_ targets: Set<String>, transitions: [String: RemoteEdit] = [:]) throws {
        try space.refreshRemote(targets, transitions: transitions)
    }

    func restorePosition(from editor: OutlineEditor, in replacement: OutlineEditor) {
        assert(editor !== replacement && (editor.workspaceID == replacement.workspaceID || editor.documentSession?.isPrivateTab == true))
        guard let ids = editor.workspace?.ids, let rows = replacement.workspace?.ids else { return }
        let point = editor.selection()
        let original = editor.lines[editor.selectedLines.lowerBound].row
        func newIndex(_ previousID: UInt64) -> Int? {
            guard let id = ids[previousID] else { return nil }
            return replacement.outline.rows.firstIndex { rows[$0.id] == id }
        }
        // If the selected row was deleted, stay at the surviving focused root.
        let selected = newIndex(point.first)
        let index = selected ?? editor.focusID.flatMap(newIndex) ?? 0
        let row = replacement.outline.rows[index]

        // The old UTF-16 column may now fall inside a character or beyond the new line.
        let text = row.text as NSString
        let start = selected == nil ? 0 : point.start
        let column = start < text.length ? text.rangeOfComposedCharacterSequence(at: start).location : text.length
        // Even an empty outline selection deletes the entire branch, including hidden attachments.
        let outline = point.outline && selected != nil && point.first == point.last && point.additional.isEmpty &&
            sameBranch(editor, at: original, replacement, at: index)
        var selection = OutlineEditor.Selection(row.id, column, outline: outline)
        // Only restore a text range if it still selects the same content within the same row.
        if selected != nil, !point.outline || outline, point.first == point.last,
           point.end > point.start, point.end <= text.length, point.additional.isEmpty, column == point.start,
           let before = editor.workspace?.parts(in: editor.outline.rows[original].text),
           let after = replacement.workspace?.parts(in: row.text),
           before.elementsEqual(after, by: samePart) {
            selection = .init(row.id, column, end: point.end, outline: point.outline, reversed: point.reversed)
        }
        replacement.restoreAfterRefresh(from: editor, row: index, selection: selection)
        replacement.scrollRangeToVisible(replacement.selectedRange())
    }

    private func sameBranch(_ old: OutlineEditor, at source: Int, _ new: OutlineEditor, at target: Int) -> Bool {
        guard let prior = old.workspace, let current = new.workspace else { return false }
        let before = old.outline.rows[old.branch(source)]
        let after = new.outline.rows[new.branch(target)]
        guard before.count == after.count else { return false }
        return before.elementsEqual(after) { a, b in
            prior.ids[a.id] == current.ids[b.id] && a.depth == b.depth &&
                a.style == b.style && a.language == b.language && a.runs == b.runs &&
                prior.parts(in: a.text).elementsEqual(current.parts(in: b.text), by: samePart)
        }
    }

    // Attachment tokens are local to each editor. The UTF-16 range also depends
    // on the exact encoding of text, including code breaks and decomposed Hangul.
    private func samePart(_ lhs: WorkspacePart, _ rhs: WorkspacePart) -> Bool {
        if let a = lhs.text, let b = rhs.text { return a.utf8.elementsEqual(b.utf8) }
        return lhs == rhs
    }
}
