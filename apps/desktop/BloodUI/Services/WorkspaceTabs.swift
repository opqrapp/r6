import Foundation

// Numeric handles are unique for the life of the desktop session. UUIDs are
// scoped to a package, even when another package is a copy of the same data.
@MainActor
final class TabStore {
    let administration = WorkspaceAdministration()
    var selected: UInt64 = 0
    var documents = [String: DesktopDocument]()
    var identifiers = [String: UInt64]()
    var keys = [UInt64: String]()
    var editing = Set<String>()
    var privateIDs = [String]()
    var visiblePrivateDocuments = [UInt64: WorkspaceEntry]()
    var previews = [String: AttachmentOrigin]()

    func retain(_ handles: Set<UInt64>) {
        documents = documents.filter { key, _ in
            identifiers[key].map(handles.contains) ?? false
        }
        privateIDs.removeAll { documents[$0] == nil }
        editing = editing.filter { documents[$0] != nil }
    }

    func clean() {
        for path in previews.keys {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: path).deletingLastPathComponent())
        }
        previews.removeAll()
    }
}

@MainActor
final class BackgroundSpace {
    let workspace: OpenWorkspace
    let tabs: TabStore
    let worker: WorkspaceSync?
    let drafts: DesktopPrivateTabs?
    let comments: DesktopDiscussions?
    var invalidated = true

    init(workspace: OpenWorkspace, tabs: TabStore, worker: WorkspaceSync?,
         drafts: DesktopPrivateTabs?, comments: DesktopDiscussions?) {
        self.workspace = workspace
        self.tabs = tabs
        self.worker = worker
        self.drafts = drafts
        self.comments = comments
    }

    func validate(in library: WorkspaceLibrary) throws {
        let binding = workspace.binding
        // Recovery and primary tabs share a remote ID but keep distinct packages.
        guard library.copies.contains(where: { $0.matches(workspace) }),
              binding.account?.userID == library.api.userID, binding.server == library.api.server,
              try WorkspaceStore.readBinding(workspace.store.db) == binding else { throw AccountError.notFound }
    }
}

extension DesktopService {
    var selected: UInt64 {
        get { tabs.selected }
        set { tabs.selected = newValue }
    }
    var documents: [String: DesktopDocument] {
        get { tabs.documents }
        set { tabs.documents = newValue }
    }
    var activePrivateIDs: [String] { tabs.privateIDs }
    var editing: Set<String> { tabs.editing }

    func changeTabs(to next: OpenWorkspace, in source: WorkspaceLibrary) -> Bool {
        guard library === source else {
            if opened != nil || !background.isEmpty { releaseTabs() }
            return false
        }
        guard let opened, opened.store.id != next.store.id else { return false }
        let retained = !documents.isEmpty
        if retained {
            let saved = BackgroundSpace(workspace: opened, tabs: tabs, worker: sync,
                                        drafts: privateSpace, comments: discussions)
            background[opened.store.id] = saved
            keepSyncing(saved, in: source)
            discussions = DesktopDiscussions()
        } else { tabs.clean() }
        let previous = background.removeValue(forKey: next.store.id)
        previous?.stop()
        tabs = previous?.tabs ?? TabStore()
        return retained
    }

    func releaseTabs() {
        tabs.clean()
        for item in background.values { item.stop(); item.tabs.clean() }
        background.removeAll()
        tabs = TabStore()
    }

    func retainTabs(_ ids: [UInt64]) {
        guard !background.isEmpty else { return }
        let handles = Set(ids)
        for (id, space) in background {
            space.tabs.retain(handles)
            if space.tabs.documents.isEmpty {
                space.stop()
                space.tabs.clean()
                background[id] = nil
            }
        }
    }

    func workspaceForTabs(_ choice: WorkspaceChoice, library: WorkspaceLibrary) async throws -> OpenWorkspace {
        if let store = choice.copy?.localID, let cached = background[store] {
            try cached.validate(in: library)
            if !library.offline {
                let current = try await library.verifiedWorkspace(choice.id)
                guard current.organizationID == choice.organizationID else { throw AccountError.notFound }
            }
            try Task.checkCancellation()
            try cached.validate(in: library)
            return cached.workspace
        }
        return try await library.openChoice(choice)
    }

    func selectWorkspaceTab(_ handle: UInt64) throws -> Data {
        guard let library, let target = background.values.first(where: { $0.tabs.keys[handle] != nil }),
              let key = target.tabs.keys[handle], target.tabs.documents[key] != nil else {
            throw WorkspaceStoreError.invalidEntry
        }
        try target.validate(in: library)
        guard try target.workspace.store.explorerEntries().contains(where: { $0.id == key }) else {
            throw WorkspaceStoreError.invalidEntry
        }
        try activate(target.workspace, in: library)
        return try catalog(selected: handle)
    }
}
