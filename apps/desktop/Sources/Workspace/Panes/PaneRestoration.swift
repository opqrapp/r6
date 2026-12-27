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
    let tab: UUID
    let location: PaneLocation
    let sharedDocument: Bool

    @MainActor init(layout: PaneLayout, tab: UUID, content: PaneContent) {
        self.layout = layout
        self.tab = tab
        location = PaneLocation(content)
        sharedDocument = content.session.hasMultipleViews
    }
}

private struct PaneArchive: Codable {
    let layout: PaneLayout
    let locations: [UUID: PaneLocation]

    private struct Legacy: Decodable {
        let layout: LegacyPaneLayout
        let locations: [UUID: PaneLocation]
    }

    static func read(for store: String) -> (archive: PaneArchive, truncated: Bool)? {
        let defaults = UserDefaults.standard
        let decoder = PropertyListDecoder()
        if let data = defaults.data(forKey: "r6.panes.2." + store) {
            guard data.count <= 2_000_000, let archive = try? decoder.decode(Self.self, from: data),
                  Set(archive.layout.tabIDs) == Set(archive.locations.keys) else { return nil }
            return (archive, false)
        }
        guard let data = defaults.data(forKey: "r6.panes.1." + store), data.count <= 2_000_000,
              let old = try? decoder.decode(Legacy.self, from: data),
              let layout = old.layout.migrate(documents: old.locations.mapValues(\.document)) else { return nil }
        let tabs = Set(layout.tabIDs)
        let archive = PaneArchive(layout: layout, locations: old.locations.filter { tabs.contains($0.key) })
        return (archive, Set(old.locations.values.map(\.document)).count > PaneLayout.tabLimit)
    }
}

extension WorkspaceWindow {
    func savePaneArchive() {
        let defaults = UserDefaults.standard
        if let currentID { defaults.set(currentID, forKey: "r6.document." + store.id) }
        var layout = paneLayout
        for other in paneWindows where other !== self {
            guard layout.appendWindow(other.paneLayout) else {
                window?.subtitle = "열린 탭이나 패널이 많아 이전 배치를 유지합니다."
                return
            }
        }
        let open = Set(layout.tabIDs)
        let locations = panes.contents.filter { open.contains($0.key) }.mapValues { PaneLocation($0) }
        let archive = PaneArchive(layout: layout, locations: locations)
        guard let data = try? PropertyListEncoder().encode(archive), data.count <= 2_000_000 else {
            window?.subtitle = "저장할 화면 배치가 너무 커서 이전 배치를 유지합니다."
            return
        }
        defaults.set(data, forKey: "r6.panes.2." + store.id)
    }

    func restorePaneArchive(requested: DocumentSession? = nil) -> Bool {
        guard paneLayout.activePane == nil, panes.contents.isEmpty,
              let (archive, truncated) = PaneArchive.read(for: store.id) else { return false }
        var layout = archive.layout
        var locations = archive.locations
        let documents = Set(entries.filter { $0.kind == .document }.map(\.id))
        for id in layout.tabIDs {
            guard let saved = locations[id], !documents.contains(saved.document) else { continue }
            layout.closeTab(id)
            locations[id] = nil
        }
        guard let first = layout.activeTab?.id else { return false }
        if let requested, locations[first]?.document != requested.id {
            if let id = layout.tabIDs.first(where: { locations[$0]?.document == requested.id }) {
                layout.selectTab(id)
            } else {
                let previous = layout.previewTabID
                if layout.selectPreview(), let previous { locations[previous] = nil }
            }
        }
        var staged = [UUID: PaneContent]()
        do {
            // A single editor uses the revision-checked caret saved by saveForClose.
            let single = archive.locations.count == 1 && layout.tabs.count == 1
            var originals = [String: PaneContent]()
            for (id, location) in locations {
                let documentID = location.document
                if let source = originals[documentID] {
                    staged[id] = try PaneContent(source.session, copying: source)
                } else {
                    let selected = requested?.id == documentID ? requested : nil
                    let session = try selected ?? document(documentID, in: store, entries: entries)
                    let content = try PaneContent(session)
                    originals[documentID] = content
                    staged[id] = content
                }
            }
            if let requested, let active = layout.activeTab?.id, staged[active] == nil {
                staged[active] = try PaneContent(requested)
            }
            assert(Set(layout.tabIDs) == Set(staged.keys))
            for (id, content) in staged {
                if !single { locations[id]?.restore(content) }
                attach(content, at: id)
            }
            applyLayout(layout, replacing: true)
            refreshPaneChrome()
            if single { restoreSavedCaret() }
            if let requested, currentID != requested.id {
                window?.subtitle = "탭을 닫은 뒤 문서를 다시 열어 주세요."
            } else if truncated {
                window?.subtitle = "이전 배치에서 최대 \(PaneLayout.tabLimit)개 문서만 열었습니다."
            }
            return true
        } catch {
            // The requested or cached session may be reused by the fallback open.
            for content in staged.values where content.editor !== content.session.editor {
                content.session.releaseView(content.editor)
            }
            return false
        }
    }

    func reopenPanes() throws {
        guard let closed = closedPanes.last else { return }
        let documentID = closed.location.document
        if !closed.sharedDocument && focusDocument(documentID) {
            closedPanes.removeLast()
            return
        }
        editor?.finishComposition()
        var layout = paneLayout
        guard layout.restoreTab(closed.tab, from: closed.layout, in: paneView.paneBounds) else { return }
        let session = try document(documentID, in: store, entries: entries)
        let source = panes.contents.values.first { $0.session === session }
        let content = try PaneContent(session, copying: source)
        closed.location.restore(content)
        closedPanes.removeLast()
        attach(content, at: closed.tab)
        applyLayout(layout)
    }
}
