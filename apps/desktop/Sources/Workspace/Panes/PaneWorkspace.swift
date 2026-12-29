import AppKit

/// Tabs share the package lock, document index and sync stream, even across windows.
@MainActor
final class PaneWorkspace {
    let store: WorkspaceStore
    let navigation: WorkspaceNavigation
    let saves = PaneSaves()
    var fileClipboard: WorkspaceFileClipboard? {
        didSet {
            for owner in selectedWindows { owner.sidebar.displayFileClipboard(fileClipboard?.transfer) }
        }
    }
    lazy var privateSync = PrivateTabSync(space: self)
    private(set) var privateEntries = [WorkspaceEntry]()
    private(set) var draftEntries = [WorkspaceEntry]()
    // Keep private rows out of byID, the ordinary sync stream and document grants.
    var explorerEntries: [WorkspaceEntry] { WorkspaceStore.mergingDrafts(draftEntries, into: entries) }

    func draft(_ id: String) -> WorkspaceEntry? {
        draftEntries.first { $0.id == id }
    }

    func explorerPath(_ id: String?) -> String {
        byID.navigationPath(id, drafts: draftEntries)
    }

    func isPrivateTab(_ id: String) -> Bool { privateEntries.contains { $0.id == id } }

    func reloadPrivateEntries() throws {
        let all = try store.existingPrivateTabStore()?.entries() ?? []
        draftEntries = try store.draftEntries(among: entries)
        if let transfer = fileClipboard?.transfer, transfer.move, transfer.source.isPrivateEntry,
           !transfer.source.matchesExplorerItem(draft(transfer.source.id)) {
            // A successful private move also publishes here before paste returns.
            fileClipboard = nil
        }
        let ordinary = Set(entries.map(\.id))
        let next = all.filter { !ordinary.contains($0.id) }
        for item in privateEntries where !ordinary.contains(item.id) { names[item.id] = nil }
        let titles = Dictionary(uniqueKeysWithValues: draftEntries.map { ($0.id, $0.name) })
        for item in next { names[item.id] = titles[item.id] ?? item.name }
        if !draftEntries.isEmpty, let personal = try store.existingPrivateTabStore(),
           draftComments.userID != personal.id {
            draftComments.open(try store.privateTabStore())
        }
        let changed = next != privateEntries
        privateEntries = next
        if changed {
            for session in sessions {
                for editor in session.editors { editor.refreshPageTitles(names) }
            }
        }
    }

    lazy var draftComments = makeDraftComments()
    var draftThreads = [CommentThread]()
    lazy var sync = PaneSync(space: self)
    var lease: WorkspaceLease?
    var remoteID: String?
    var name: String
    var access: CollaborationAccess? {
        didSet {
            if access?.canOrganize == false, fileClipboard != nil {
                cancelFileTransfer("편집 권한이 없어 붙여넣기를 취소했습니다.")
            }
        }
    }
    private(set) var entries = [WorkspaceEntry]()
    private(set) var names = [String: String]()
    private(set) var byID = [String: WorkspaceEntry]()
    private let hosts = NSHashTable<WorkspaceWindow>.weakObjects()

    init(store: WorkspaceStore) {
        self.store = store
        name = store.name
        navigation = WorkspaceNavigation(store: store)
    }

    convenience init(_ opened: OpenWorkspace, name: String) {
        self.init(store: opened.store)
        lease = opened.lease
        remoteID = opened.binding.workspace
        self.name = name
    }

    var windows: [WorkspaceWindow] { hosts.allObjects }
    var selectedWindows: [WorkspaceWindow] { windows.filter { $0.space === self } }

    func join(_ window: WorkspaceWindow) { hosts.add(window) }

    func leave(_ window: WorkspaceWindow) {
        hosts.remove(window)
        guard windows.isEmpty else { return }
        // Closing the last tab of one space can race its final autosave in a mixed window.
        if sync.running, window.store !== store, let app = window.finding.application, let library = app.current {
            do { try app.finishUploads(self, library: library) }
            catch { NSLog("닫은 탭의 변경 사항 전송 대기: %@", error.localizedDescription) }
        }
        sync.stop()
        lease = nil
    }

    func publish(_ list: [WorkspaceEntry]) {
        entries = list
        byID = Dictionary(uniqueKeysWithValues: list.lazy.map { ($0.id, $0) })
        if let transfer = fileClipboard?.transfer, transfer.move, !transfer.source.isPrivateEntry,
           !transfer.source.matchesExplorerItem(byID[transfer.source.id]) {
            cancelFileTransfer("원본 항목이 변경되어 이동을 취소했습니다.")
        }
        names = Dictionary(uniqueKeysWithValues: list.lazy.filter { $0.kind == .document }.map { ($0.id, $0.name) })
        for item in privateEntries where byID[item.id] == nil { names[item.id] = draft(item.id)?.name ?? item.name }
        for session in sessions {
            for editor in session.editors { editor.refreshPageTitles(names) }
        }
    }

    func recordRevision(_ session: DocumentSession) {
        if session.isPrivateTab {
            if let index = draftEntries.firstIndex(where: { $0.id == session.id }) {
                draftEntries[index].revision = session.revision
            }
            if let index = privateEntries.firstIndex(where: { $0.id == session.id }) {
                privateEntries[index].revision = session.revision
            }
            return
        }
        guard session.editor.workspaceID == store.id,
              let index = entries.firstIndex(where: { $0.id == session.id }) else { return }
        entries[index].revision = session.revision
        byID[session.id] = entries[index]
    }

    var sessions: [DocumentSession] {
        var seen = Set<ObjectIdentifier>()
        return windows.flatMap { window in
            window.paneLayout.tabIDs.compactMap { id -> DocumentSession? in
                guard let content = window.panes.contents[id], content.space === self,
                      seen.insert(ObjectIdentifier(content.session)).inserted else { return nil }
                return content.session
            }
        }
    }

    func owner(of document: String, preferring window: WorkspaceWindow? = nil)
        -> (window: WorkspaceWindow, tab: UUID)? {
        if let window, let tab = preferredTab(for: document, in: window) { return (window, tab) }
        for other in windows where other !== window {
            if let tab = preferredTab(for: document, in: other) { return (other, tab) }
        }
        return nil
    }

    private func preferredTab(for document: String, in window: WorkspaceWindow) -> UUID? {
        let layout = window.paneLayout
        func matches(_ tab: UUID) -> Bool {
            guard let content = window.panes.contents[tab] else { return false }
            return content.space === self && content.session.id == document
        }
        if let active = layout.activeGroup {
            if matches(active.active) { return active.active }
            if let tab = active.tabs.first(where: { matches($0.id) }) { return tab.id }
        }
        for group in layout.groups where matches(group.active) { return group.active }
        return layout.tabIDs.first(where: matches)
    }
}

extension WorkspaceWindow {
    var openSpaces: [PaneWorkspace] {
        var spaces = [store.id: space]
        for content in panes.contents.values { spaces[content.space.store.id] = content.space }
        return Array(spaces.values)
    }

    func workspace(for session: DocumentSession) -> PaneWorkspace {
        if let content = panes.contents.values.first(where: { $0.session === session }) { return content.space }
        precondition(session.editor.workspaceID == store.id)
        return space
    }

    /// Release a package only after a moved tab belongs to its new window.
    func reconcileSpaces(closing: Bool = false) {
        var next = [String: PaneWorkspace]()
        if !closing {
            next[store.id] = space
            if let origin = finding.tabs?.space { next[origin.store.id] = origin }
            for tab in paneLayout.tabIDs {
                guard let content = panes.contents[tab] else { continue }
                next[content.space.store.id] = content.space
            }
        }
        for item in next.values { item.join(self) }
        for previous in hostedSpaces.values where next[previous.store.id] !== previous {
            previous.leave(self)
        }
        hostedSpaces = next
    }

    func selectWorkspace(_ next: PaneWorkspace) {
        guard space !== next else { return }
        collaboration.reset()
        space = next
        next.join(self)
        sidebar.shortcutDocument = nil
        panel.organizationID = next.sync.binding?.account?.organizationID
        syncUI.start(in: self)
        updateName(next.name)
        window?.subtitle = ""
        if let app = finding.application, let library = app.current {
            app.configure(self, library: library)
            if next.sync.running { collaboration.start() }
        }
        setEditingAccess()
    }
}
