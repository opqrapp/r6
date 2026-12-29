import AppKit

/// Each tab keeps its own editor and viewport as the shared session changes focus.
@MainActor
struct PaneContent {
    let session: DocumentSession
    let space: PaneWorkspace
    let editor: OutlineEditor
    let scroll: NSScrollView

    var visibility: WorkspaceEntry.Visibility {
        guard session.isPrivateTab else { return .workspace }
        // Legacy temporary tabs have no explorer entry.
        return space.draft(session.id)?.visibility ?? .draft
    }

    init(_ session: DocumentSession, space: PaneWorkspace, copying source: PaneContent? = nil) throws {
        precondition(session.editor.workspaceID == (session.privateStore ?? space.store).id)
        self.space = space
        self.session = session
        if let source {
            let view = try session.duplicateView(from: source.editor)
            editor = view.editor
            scroll = view.scroll
        } else {
            guard !session.hasMultipleViews else { throw WorkspaceIssue("이미 열린 문서입니다.") }
            editor = session.editor
            scroll = session.scroll
            editor.setHidesCompletedRows(false)
        }
    }
}

@MainActor
final class WorkspacePanes {
    weak var primary: WorkspaceWindow?
    private(set) var contents: [UUID: PaneContent] = [:]
    private var idle: [DocumentSession] = []
    var switching = false

    var sessions: [DocumentSession] {
        var seen = Set<ObjectIdentifier>()
        return contents.values.compactMap { seen.insert(ObjectIdentifier($0.session)).inserted ? $0.session : nil }
    }

    func owner(of document: String) -> (window: WorkspaceWindow, tab: UUID)? {
        primary?.space.owner(of: document, preferring: primary)
    }

    func session(for document: String, in space: PaneWorkspace? = nil) -> DocumentSession? {
        guard let (owner, tab) = (space ?? primary?.space)?.owner(of: document) else { return nil }
        return owner.panes.contents[tab]?.session
    }

    func cached(_ id: String, in store: WorkspaceStore) -> DocumentSession? {
        idle.last { $0.id == id && $0.editor.workspaceID == store.id }
    }

    func install(_ content: PaneContent, at id: UUID) {
        if let previous = contents[id], previous.editor !== content.editor { release(id) }
        idle.removeAll { $0.id == content.session.id && $0.editor.workspaceID == content.editor.workspaceID }
        precondition(contents.allSatisfy { tab, other in
            (tab == id || other.editor !== content.editor) &&
                (other.space !== content.space || other.session.id != content.session.id || other.session === content.session)
        })
        contents[id] = content
    }

    func release(_ id: UUID) {
        guard let previous = contents[id] else { return }
        previous.editor.finishComposition()
        contents[id] = nil
        let session = previous.session
        session.releaseView(previous.editor)
        if !session.isPrivateTab && !session.dirty && !contents.values.contains(where: { $0.session === session }) {
            idle.append(session)
            if idle.count > 8 { idle.removeFirst() }
        }
    }

    func leaveWorkspace() {
        for id in Array(contents.keys) { release(id) }
    }
}

/// Tabs can move between windows. Back and forward belong to the window that made the visit.
struct PaneHistory {
    private var visits: [UUID] = []
    private var position = 0

    mutating func visit(_ id: UUID) {
        if !visits.isEmpty {
            if visits[position] == id { return }
            visits.removeSubrange(visits.index(after: position)...)
        }
        visits.append(id)
        if visits.count > 128 { visits.removeFirst() }
        position = visits.index(before: visits.endIndex)
    }

    mutating func step(back: Bool, in layout: PaneLayout) -> UUID? {
        guard visits.indices.contains(position) else { return nil }
        let local = Set(layout.tabIDs)
        let earlier = visits.indices.prefix(upTo: position)
        let later = visits.indices.suffix(from: visits.index(after: position))
        func eligible(_ index: Int) -> Bool {
            let id = visits[index]
            return id != layout.activeTab?.id && local.contains(id)
        }
        guard let index = back ? earlier.last(where: eligible) : later.first(where: eligible) else { return nil }
        position = index
        return visits[index]
    }
}

extension WorkspaceWindow {
    func paneScroll(_ id: UUID) -> NSScrollView? { panes.contents[id]?.scroll }

    func paneTitle(_ id: UUID) -> String {
        guard let content = panes.contents[id] else { return "" }
        let title = content.space.names[content.session.id] ?? "제목 없음"
        let branch = content.editor.focusedWorkspaceRow?.navigationTitle
        let warning = content.space.saves.failures[content.session.id] == nil ? "" : "저장 실패 · "
        return warning + title + (branch.map { " › " + String($0.prefix(50)) } ?? "")
    }

    func attach(_ content: PaneContent, at id: UUID) {
        panes.install(content, at: id)
        let view = content.editor
        let session = content.session
        view.trackSharedEdits = !session.isPrivateTab && content.space.sync.binding != nil
        view.isEditable = session.isPrivateTab ? !session.privateActionPending : (content.space.access?.canEdit ?? true)
        view.onPaneActivate = { [weak self, weak view] in
            guard let self, !panes.switching, paneLayout.activeTab?.id != id,
                  panes.contents[id]?.editor === view else { return }
            activateTab(id, focusEditor: false)
        }
        view.onFindInteraction = { [weak self] in
            guard let self else { return }
            if finding.tabs != nil { commitFindTab() }
            leaveFindPreview()
        }
        view.onWorkspaceChange = { [weak self, weak session, weak view] change in
            guard let self, let session, let view, panes.contents[id]?.editor === view else { return }
            session.changed(change, from: view)
            keepTab(id)
            for owner in paneWindows where owner.current === session {
                owner.clearFindHighlight()
                if let editor = owner.editor { owner.commentUI.panel.refreshQuotes(in: editor, change: change) }
                if !session.isPrivateTab { owner.detail.presence.edited(change) }
            }
            findContentChanged(in: workspace(for: session))
            scheduleAutosave(session)
        }
        view.onFocusChange = { [weak self, weak view] in
            // A remote deletion can also clear the branch path of a background tab.
            guard let self, let view, panes.contents[id]?.editor === view, !panes.switching else { return }
            if editor === view { panel.render() }
            paneView.render(in: self)
        }
        view.onCompletionVisibilityChange = { [weak self, weak view] in
            guard let self, let view, panes.contents[id]?.editor === view, !panes.switching,
                  let group = paneLayout.group(for: id), group.active == id else { return }
            paneView.tiles[group.id]?.refreshCompletedRows(in: self, editor: view)
        }
        configurePageCommand(in: view, space: content.space)
        view.refreshPageTitles(content.space.names)
        session.onPageRename = { [weak panes, weak session] title in
            if let session { panes?.primary?.pageRenamed(session, to: title) }
        }
        view.onOpenPart = { [weak self, weak view] part in
            guard let self, let view, panes.contents[id]?.editor === view else { return }
            if view !== editor { activateTab(id) }
            guard view === editor else { return }
            if part.type == .link, let target = part.fileID, paneNames[target] != nil {
                do { try openDocument(target) } catch { showError(error) }
            } else {
                openAttachment(part)
            }
        }
    }

    @discardableResult
    func focusDocument(_ id: String, in target: PaneWorkspace? = nil, keep: Bool = true) -> Bool {
        guard let (owner, tab) = (target ?? space).owner(of: id, preferring: self) else { return false }
        if keep { owner.keepTab(tab) }
        owner.activateTab(tab)
        if owner !== self { owner.window?.makeKeyAndOrderFront(nil) }
        return true
    }

    func activateTab(_ id: UUID, focusEditor: Bool = true) {
        var layout = paneLayout
        guard layout.selectTab(id) else { return }
        applyLayout(layout, focusEditor: focusEditor)
        // The tab list can reselect the current document after its tab scrolled out of view.
        if focusEditor, paneLayout.activeTab?.id == id, paneView.tabBar.tabs[id]?.isHidden == true {
            paneView.tabBar.positionTabs(revealSelection: true)
        }
    }

    func activatePane(_ id: UUID, focusEditor: Bool = true) {
        var layout = paneLayout
        guard layout.focus(id) else { return }
        applyLayout(layout, focusEditor: focusEditor)
    }

    /// No store reads or session reconstruction on this path. A switch must not wait for SQLite.
    func applyLayout(_ layout: PaneLayout, focusEditor: Bool = true, replacing: Bool = false,
                     findPreview: Bool = false) {
        guard let id = layout.activeTab?.id, let content = panes.contents[id], !panes.switching else { return }
        panes.switching = true
        defer { panes.switching = false }
        // Moving the selected tab reattaches its text view even when its ID stays the same.
        let changed = replacing || id != paneLayout.activeTab?.id || layout.activePane != paneLayout.activePane
        if !findPreview && layout != paneLayout {
            finding.preview?.restore()
            leaveFindPreview()
        }
        if changed && !replacing {
            editor?.finishComposition()
            editor?.endTypingGroup()
            if commentUI.isComposing { commentUI.panel.composer.input.unmarkText() }
        }
        // Finishing composition may have promoted the outgoing preview during this switch.
        var layout = layout
        for group in layout.groups {
            if let preview = group.previewTabID, let old = paneLayout.group(for: preview),
               old.previewTabID != preview {
                layout.keepTab(preview)
            }
        }
        let switched = content.space !== space
        paneLayout = layout
        if switched { selectWorkspace(content.space) }
        reconcileSpaces()
        if content.session.isPrivateTab { content.space.privateSync.wake() }
        if !findPreview && finding.tabs == nil { paneHistory.visit(id) }
        content.session.activate(content.editor)
        if paneView.superview == nil {
            detail.body.subviews.forEach { $0.removeFromSuperview() }
            paneView.frame = detail.body.bounds
            paneView.autoresizingMask = [.width, .height]
            detail.body.addSubview(paneView)
        }
        assert(layout.tabIDs.allSatisfy { panes.contents[$0] != nil })
        paneView.render(in: self)
        let responder = layout.activePane.flatMap { paneView.tiles[$0]?.contentResponder(for: content.editor) }
        window?.initialFirstResponder = responder
        if focusEditor && window?.firstResponder !== responder { window?.makeFirstResponder(responder) }
        // Closing a background tab can remove this window's last unsaved document.
        updateStatus()
        guard changed else { return }
        if switched { refreshPaneChrome() }
        else { sidebar.activateDocument(content.session.id) }
        panel.render()
        detail.presence.didShowDocument()
        commentUI.showDocument()
    }
}
