import AppKit

/// Keep only local navigation data. Row IDs are portable across reloads, outline indices are not.
struct PaneLocation: Codable {
    let document: String
    let row: String?
    let column: Int
    let focus: String?
    let folds: Set<String>
    let collapsed: Bool
    let scroll: CGFloat

    @MainActor init(_ content: PaneContent) {
        let editor = content.editor
        document = content.session.id
        row = editor.workspaceRowID
        column = editor.selection().start
        let state = editor.branchState
        focus = state.focus
        folds = Set(state.folds.prefix(1024))
        collapsed = state.collapsed
        scroll = content.scroll.contentView.bounds.minY
    }

    @MainActor func restore(_ view: PaneContent) {
        let editor = view.editor
        guard let row, let ids = editor.workspace?.ids,
              let index = editor.outline.rows.firstIndex(where: { ids[$0.id] == row }) else { return }
        let item = editor.outline.rows[index]
        let caret = OutlineEditor.Selection(item.id, item.collaborationColumn(column))
        let state = OutlineEditor.BranchState(folds: folds, focus: focus, collapsed: collapsed)
        let point = editor.restoreVisibility(state, at: index, selection: caret)
        editor.present(editor.outline, at: point, scrollToCaret: false, reuse: .matching)
        if scroll.isFinite && scroll >= 0 { editor.scroll(NSPoint(x: 0, y: min(scroll, editor.bounds.height))) }
    }
}

struct ClosedPanes {
    let layout: PaneLayout
    let tab: UUID?
    let locations: [UUID: PaneLocation]

    @MainActor init(layout: PaneLayout, tab: UUID?, contents: [UUID: PaneContent], ids: [UUID]) {
        self.layout = layout
        self.tab = tab
        locations = Dictionary(uniqueKeysWithValues: ids.compactMap { id in
            contents[id].map { (id, PaneLocation($0)) }
        })
    }
}

private struct PaneArchive: Codable {
    let layout: PaneLayout
    let locations: [UUID: PaneLocation]
}

extension WorkspaceWindow {
    private var paneArchiveKey: String { "r6.panes.1." + store.id }

    func savePaneArchive() {
        let defaults = UserDefaults.standard
        if let currentID { defaults.set(currentID, forKey: "r6.document." + store.id) }
        guard !panes.contents.isEmpty else {
            defaults.removeObject(forKey: paneArchiveKey)
            return
        }
        // A workspace has one launch archive. Keep detached tabs with their entire split tree.
        var layout = paneLayout
        for other in paneWindows where other !== self {
            for tab in other.paneLayout.tabs {
                layout.restoreTab(tab.id, from: other.paneLayout, at: layout.tabs.endIndex)
            }
        }
        if let active = paneLayout.activeTab { layout.selectTab(active.id) }
        let open = Set(layout.panes)
        let locations = panes.contents.filter { open.contains($0.key) }.mapValues { PaneLocation($0) }
        let archive = PaneArchive(layout: layout, locations: locations)
        guard let data = try? PropertyListEncoder().encode(archive), data.count <= 2_000_000 else {
            defaults.removeObject(forKey: paneArchiveKey)
            return
        }
        defaults.set(data, forKey: paneArchiveKey)
    }

    func restorePaneArchive(requested: DocumentSession? = nil) -> Bool {
        guard paneLayout.activePane == nil, let data = UserDefaults.standard.data(forKey: paneArchiveKey),
              data.count <= 2_000_000, let archive = try? PropertyListDecoder().decode(PaneArchive.self, from: data),
              Set(archive.layout.panes) == Set(archive.locations.keys) else { return false }
        var layout = archive.layout
        var locations = archive.locations
        let documents = Set(entries.filter { $0.kind == .document }.map(\.id))
        for (id, saved) in archive.locations where !documents.contains(saved.document) {
            layout.close(id)
            locations[id] = nil
        }
        guard let first = layout.activePane else { return false }
        if let requested, locations[first]?.document != requested.id {
            if let id = layout.panes.first(where: { locations[$0]?.document == requested.id }) {
                layout.focus(id)
            } else if layout.selectPreview(), let target = layout.activePane {
                locations[target] = nil
            }
        }
        do {
            // A single panel uses the revision-checked caret saved by saveForClose.
            let single = archive.locations.count == 1 && layout.tabs.count == 1
            var staged = try prepareLocations(locations, requested: requested, restorePositions: !single)
            if let requested, let active = layout.activePane, staged[active] == nil {
                staged[active] = try PaneContent(requested)
            }
            for (id, content) in staged { attach(content, at: id) }
            applyLayout(layout, replacing: true)
            refreshPaneChrome()
            if single { restoreSavedCaret() }
            if let requested, currentID != requested.id {
                window?.subtitle = "탭을 닫은 뒤 문서를 다시 열어 주세요."
            }
            return true
        } catch {
            // Fall back to the ordinary last document if one of the saved views cannot be opened.
            return false
        }
    }

    func reopenPanes() throws {
        guard let closed = closedPanes.last, let id = closed.locations.keys.first else { return }
        var layout = paneLayout
        if let tab = closed.tab {
            guard layout.restoreTab(tab, from: closed.layout) else { return }
        } else {
            guard layout.restore(id, from: closed.layout, in: paneView.paneBounds) else { return }
        }
        if let restored = layout.activeTab { layout.keepTab(restored.id) }
        editor?.finishComposition()
        let staged = try prepareLocations(closed.locations)
        closedPanes.removeLast()
        for (id, content) in staged { attach(content, at: id) }
        applyLayout(layout)
    }

    private func prepareLocations(_ locations: [UUID: PaneLocation], requested: DocumentSession? = nil,
                                  restorePositions: Bool = true) throws -> [UUID: PaneContent] {
        var sessions = [String: DocumentSession]()
        var staged = [UUID: PaneContent]()
        do {
            for (id, location) in locations {
                let doc = location.document
                let open = sessions[doc] ?? panes.session(for: doc)
                let selected = requested?.id == doc ? requested : nil
                let session = try open ?? selected ?? document(doc, in: store, entries: entries)
                let content = try PaneContent(session, duplicating: open?.editor)
                staged[id] = content
                sessions[doc] = session
                if restorePositions { location.restore(content) }
            }
            return staged
        } catch {
            for view in staged.values { view.session.releaseView(view.editor) }
            throw error
        }
    }
}
