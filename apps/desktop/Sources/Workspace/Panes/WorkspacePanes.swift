import AppKit

/// A pane keeps its own text view, even when another pane shows the same document.
@MainActor
struct PaneContent {
    let session: DocumentSession
    let editor: OutlineEditor
    let scroll: NSScrollView

    init(_ session: DocumentSession, duplicating source: OutlineEditor? = nil) throws {
        self.session = session
        if let source {
            let copy = try session.duplicateView(from: source)
            guard let editor = copy.documentView as? OutlineEditor else {
                throw WorkspaceIssue("분할한 편집기를 열 수 없습니다.")
            }
            self.editor = editor
            scroll = copy
        } else {
            editor = session.editor
            scroll = session.scroll
        }
    }
}

@MainActor
final class WorkspacePanes {
    weak var primary: WorkspaceWindow?
    let saves = PaneSaves()
    private(set) var contents: [UUID: PaneContent] = [:]
    private var idle: [DocumentSession] = []
    private var visits: [UUID] = []
    private var position = 0
    var switching = false

    var sessions: [DocumentSession] {
        var seen = Set<String>()
        return contents.values.compactMap { seen.insert($0.session.id).inserted ? $0.session : nil }
    }

    func session(for document: String) -> DocumentSession? {
        contents.values.first { $0.session.id == document }?.session
    }

    func cached(_ id: String, in store: WorkspaceStore) -> DocumentSession? {
        idle.last { $0.id == id && $0.editor.workspaceID == store.id }
    }

    func preferred(_ document: String, in layout: PaneLayout) -> UUID? {
        func matches(_ id: UUID) -> Bool { contents[id]?.session.id == document }
        if let active = layout.activePane, matches(active) { return active }
        let here = layout.activeTab?.panes ?? []
        let order = visits.prefix(position + 1).reversed()
        let local = layout.panes
        return order.first { here.contains($0) && matches($0) } ?? here.first { matches($0) }
            ?? order.first { local.contains($0) && matches($0) } ?? local.first { matches($0) }
    }

    func install(_ content: PaneContent, at id: UUID) {
        if let previous = contents[id], previous.editor !== content.editor { release(id) }
        idle.removeAll { $0.id == content.session.id && $0.editor.workspaceID == content.editor.workspaceID }
        contents[id] = content
    }

    func release(_ id: UUID) {
        guard let previous = contents[id] else { return }
        previous.editor.finishComposition()
        contents[id] = nil
        let session = previous.session
        session.releaseView(previous.editor)
        if !session.dirty && !contents.values.contains(where: { $0.session === session }) {
            idle.append(session)
            if idle.count > 8 { idle.removeFirst() }
        }
    }

    func leaveWorkspace() {
        for id in Array(contents.keys) { release(id) }
        visits.removeAll()
        position = 0
    }

    func visit(_ id: UUID) {
        if !visits.isEmpty {
            if visits[position] == id { return }
            visits.removeSubrange((position + 1)...)
        }
        visits.append(id)
        if visits.count > 128 { visits.removeFirst() }
        position = visits.count - 1
    }

    func step(back: Bool, in layout: PaneLayout) -> UUID? {
        guard visits.indices.contains(position) else { return nil }
        let local = Set(layout.panes)
        let earlier = visits.indices.prefix(upTo: position)
        let later = visits.indices.suffix(from: visits.index(after: position))
        func eligible(_ index: Int) -> Bool {
            let id = visits[index]
            return id != layout.activePane && local.contains(id)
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
        let title = paneNames[content.session.id] ?? "제목 없음"
        let branch = content.editor.focusedWorkspaceRow?.navigationTitle
        let warning = saves.failures[content.session.id] == nil ? "" : "저장 실패 · "
        return warning + title + (branch.map { " › " + String($0.prefix(50)) } ?? "")
    }

    func attach(_ content: PaneContent, at id: UUID) {
        panes.install(content, at: id)
        let view = content.editor
        let session = content.session
        view.trackSharedEdits = syncUI.binding != nil
        view.isEditable = canEdit
        view.onPaneActivate = { [weak self, weak view] in
            guard let self, !panes.switching, paneLayout.activePane != id,
                  panes.contents[id]?.editor === view else { return }
            activatePane(id, focusEditor: false)
        }
        view.onFindInteraction = { [weak self] in self?.clearFindHighlight() }
        view.onWorkspaceChange = { [weak self, weak session, weak view] change in
            guard let self, let session, let view, panes.contents[id]?.editor === view else { return }
            session.changed(change, from: view)
            for owner in paneWindows {
                owner.keepPreview(for: session.id)
                guard owner.current === session else { continue }
                owner.clearFindHighlight()
                if let editor = owner.editor { owner.commentUI.panel.quote?.refresh(in: editor, change: change) }
                owner.detail.presence.edited(change)
            }
            findContentChanged()
            scheduleAutosave(session)
        }
        view.onFocusChange = { [weak self, weak view] in
            guard let self, let view, editor === view, !panes.switching else { return }
            panel.render()
            paneView.render(in: self)
        }
        configurePageCommand(in: view)
        view.refreshPageTitles(paneNames)
        session.onPageRename = { [weak panes, weak session] title in
            if let session { panes?.primary?.pageRenamed(session, to: title) }
        }
        view.onOpenPart = { [weak self] part in
            guard let self else { return }
            if part.type == .link, let target = part.fileID, paneNames[target] != nil {
                do { try openDocument(target) } catch { showError(error) }
            } else {
                openAttachment(part)
            }
        }
    }

    func activatePane(_ id: UUID, focusEditor: Bool = true) {
        var layout = paneLayout
        guard layout.focus(id) || layout.activePane == id else { return }
        applyLayout(layout, focusEditor: focusEditor)
    }

    /// No store reads or session reconstruction on this path. A switch must not wait for SQLite.
    func applyLayout(_ layout: PaneLayout, focusEditor: Bool = true, replacing: Bool = false) {
        guard let id = layout.activePane, let content = panes.contents[id], !panes.switching else { return }
        panes.switching = true
        defer { panes.switching = false }
        let changed = replacing || id != paneLayout.activePane
        if changed && !replacing {
            finding.opening = nil
            previewFindHit(nil)
            editor?.finishComposition()
            editor?.endTypingGroup()
            if commentUI.isComposing { commentUI.panel.composer.input.unmarkText() }
        }
        // Committing marked text can promote a tab after this layout was prepared.
        // Only a newly inserted tab can gain preview status.
        var layout = layout
        if let preview = layout.previewTabID, preview != paneLayout.previewTabID,
           paneLayout.tabs.contains(where: { $0.id == preview }) {
            layout.keepTab(preview)
        }
        paneLayout = layout
        detail.paneMinimumWidth = max(300, layout.activeTab?.tree.minimumSize.width ?? 0)
        panes.visit(id)
        if !paneWindows.contains(where: { $0 !== self && $0.window?.isKeyWindow == true && $0.current === content.session }) {
            content.session.activate(content.editor)
        }
        if paneView.superview == nil {
            detail.body.subviews.forEach { $0.removeFromSuperview() }
            paneView.frame = detail.body.bounds
            paneView.autoresizingMask = [.width, .height]
            detail.body.addSubview(paneView)
        }
        assert(layout.panes.allSatisfy { panes.contents[$0] != nil })
        paneView.render(in: self)
        window?.initialFirstResponder = content.editor
        if focusEditor && window?.firstResponder !== content.editor { window?.makeFirstResponder(content.editor) }
        guard changed else { return }
        sidebar.activateDocument(content.session.id)
        panel.render()
        updateStatus()
        detail.presence.didShowDocument()
        commentUI.showDocument()
    }
}
