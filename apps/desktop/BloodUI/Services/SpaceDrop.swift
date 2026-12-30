import Foundation

// Drag metadata identifies the displayed rows only. The expanded transfer, including
// any descendants, is always rebuilt from the actual package before review.
struct DesktopSpaceDrop: Decodable {
    let source: UInt64
    let window: UInt64
    let items: [DesktopExplorerItem]
    let folder: UInt64
    let moving: Bool

    func selected(resolve: (UInt64) throws -> WorkspaceEntry,
                  number: (String) -> UInt64) throws -> [WorkspaceEntry] {
        guard !items.isEmpty, items.count <= 1024, Set(items.map(\.id)).count == items.count else {
            throw WorkspaceStoreError.invalidEntry
        }
        return try items.map { item in
            let entry = try resolve(item.id)
            let row = DesktopExplorerItem(entry, number: number)
            guard item.id == row.id, item.parent == row.parent, item.kind == row.kind,
                  item.name == row.name, item.draft == row.draft,
                  (item.personal ?? false) == (row.personal ?? false) else {
                throw AccountError.transfer("changed")
            }
            return entry
        }
    }

    static func resolve(_ snapshot: [WorkspaceEntry], in store: WorkspaceStore) throws -> [WorkspaceEntry] {
        if snapshot.isEmpty { return [] }
        let index = Dictionary(uniqueKeysWithValues: try store.explorerEntries().map { ($0.id, $0) })
        return try snapshot.map { expected in
            // The metadata-only endpoint never provides asset IDs or text revisions.
            guard let item = index[expected.id], item.parent == expected.parent, item.kind == expected.kind,
                  item.name == expected.name, item.visibility == expected.visibility,
                  expected.assetID == nil || item.assetID == expected.assetID else {
                throw AccountError.transfer("changed")
            }
            return item
        }
    }

    @MainActor
    static func roots(_ selected: [WorkspaceEntry], store: WorkspaceStore, tabs: TabStore?) throws -> [WorkspaceEntry] {
        let expanded = try store.transferSelection(selected)
        guard expanded.count <= 1024 else { throw SyncFailure.size }
        try tabs?.checkTransferEditors(expanded)
        let ids = Set(expanded.map(\.id))
        return selected.filter { $0.isPrivateEntry || !ids.contains($0.parent ?? "") }
    }
}

extension TabStore {
    func checkTransferEditors(_ entries: [WorkspaceEntry]) throws {
        for item in entries {
            guard !editing.contains(item.id) else { throw SyncFailure.busy }
            if let cached = documents[item.id], cached.revision != item.revision {
                throw WorkspaceStoreError.conflict
            }
        }
    }
}

extension DesktopService {
    private func validateSidebarSpace(_ space: OpenWorkspace, choice: WorkspaceChoice, handle: UInt64,
                                      library: WorkspaceLibrary, transfer: Bool = false) throws {
        try Task.checkCancellation()
        let current = try sidebarChoice(handle, library: library, transfer: transfer)
        guard current.name == choice.name, current.organizationID == choice.organizationID,
              current.id == choice.id, current.copy?.matches(space) == true,
              choice.copy == nil || choice.copy?.localID == space.store.id,
              space.binding.server == library.api.server, space.binding.account?.userID == library.api.userID,
              try WorkspaceStore.readBinding(space.store.db) == space.binding else {
            throw AccountError.transfer("changed")
        }
    }

    private func checkOrganizing(_ choice: WorkspaceChoice, library: WorkspaceLibrary) throws {
        guard let group = library.profile.organizationsByID[choice.organizationID],
              DesktopSpace.allowsOrganizing(choice, group: group) else { throw AccountError.rejected(403) }
    }

    func openPreviewItem(_ request: DesktopRequest, active: OpenWorkspace,
                         library: WorkspaceLibrary) async throws -> PanelResult {
        let organize = request.command == 255
        guard let id = UInt64(request.text), id != 0 || organize else { throw WorkspaceStoreError.invalidEntry }
        let choice = try sidebarChoice(request.target, library: library)
        if organize { try checkOrganizing(choice, library: library) }
        let snapshot = try id == 0 ? nil : sidebarSpaces.captured(id, space: request.target, window: request.window ?? 0)
        guard choice.copy?.matches(active) != true, organize || snapshot?.kind != .folder else {
            throw WorkspaceStoreError.invalidEntry
        }
        let next = try await workspaceForTabs(choice, library: library)
        try validateSidebarSpace(next, choice: choice, handle: request.target, library: library)
        guard opened?.store === active.store else { throw AccountError.notFound }
        if organize {
            try checkOrganizing(library.currentChoice(choice), library: library)
            guard next.binding.account?.documentID == nil,
                  library.access(for: next.binding, at: next.store.url)?.canOrganize != false else {
                throw AccountError.rejected(403)
            }
        }
        let entries = try DesktopSpaceDrop.resolve(snapshot.map { [$0] } ?? [], in: next.store)
        if organize { try background[next.store.id]?.tabs.checkTransferEditors(entries) }
        try activate(next, in: library)
        let handle = snapshot.map { number($0.id) } ?? 0
        if organize { return PanelResult(rows: [], switched: true, activatedItem: handle) }
        if snapshot?.kind == .file { return PanelResult(rows: [], switched: true, openedFile: handle) }
        return PanelResult(rows: [], switched: true, jump: handle)
    }

    func reviewSpaceDrop(_ request: DesktopRequest, document: UInt64, active: OpenWorkspace,
                         library: WorkspaceLibrary) async throws -> PanelResult {
        transfer = DesktopTransfer()
        let drop = try JSONDecoder().decode(DesktopSpaceDrop.self, from: Data(request.text.utf8))
        guard drop.source != request.target else { throw WorkspaceStoreError.invalidEntry }
        let from = try sidebarChoice(drop.source, library: library, transfer: true)
        let to = try sidebarChoice(request.target, library: library, transfer: true)
        let current = from.copy?.matches(active) == true
        let targetActive = to.copy?.matches(active) == true
        let local = current ? try active.store.explorerEntries() : []
        let index = Dictionary(uniqueKeysWithValues: local.map { (number($0.id), $0) })
        let selected = try drop.selected { id in
            if !current { return try sidebarSpaces.captured(id, space: drop.source, window: drop.window) }
            guard let item = index[id] else { throw AccountError.transfer("changed") }
            return item
        } number: { uuid in
            current ? number(uuid) : sidebarSpaces.number(uuid, space: drop.source, service: self)
        }
        let parent = try dropFolder(drop, request: request, active: targetActive)

        let source = current ? active : try await workspaceForTabs(from, library: library)
        try validateSidebarSpace(source, choice: from, handle: drop.source, library: library, transfer: true)
        let target = targetActive ? active : try await workspaceForTabs(to, library: library)
        try validateSidebarSpace(target, choice: to, handle: request.target, library: library, transfer: true)
        try validateSidebarSpace(source, choice: from, handle: drop.source, library: library, transfer: true)
        guard opened?.store === active.store, source.store.id != target.store.id else {
            throw AccountError.transfer("changed")
        }
        let fresh = try DesktopSpaceDrop.resolve(selected, in: source.store)
        let state = current ? tabs : background[source.store.id]?.tabs
        let roots = try DesktopSpaceDrop.roots(fresh, store: source.store, tabs: state)
        let folder = try parent.flatMap { try DesktopSpaceDrop.resolve([$0], in: target.store).first }
        return try await reviewTransfer(roots, move: drop.moving, folder: folder, source: source, target: target,
                                        destination: to, library: library, document: document, fromDrop: true)
    }

    func dropFolder(_ drop: DesktopSpaceDrop, request: DesktopRequest, active: Bool) throws -> WorkspaceEntry? {
        guard drop.folder != 0 else { return nil }
        // The receiving window can differ from the one holding the source snapshot.
        let window = request.window ?? drop.window
        let folder = try active ? entry(drop.folder)
            : sidebarSpaces.captured(drop.folder, space: request.target, window: window)
        guard folder.kind == .folder, !folder.isPrivateEntry else { throw WorkspaceStoreError.invalidEntry }
        return folder
    }
}
