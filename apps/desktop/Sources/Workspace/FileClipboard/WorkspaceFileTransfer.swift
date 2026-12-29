import Foundation

extension WorkspaceEntry {
    // Saving text changes a document's revision without changing the selected explorer item.
    func matchesExplorerItem(_ other: WorkspaceEntry?) -> Bool {
        guard let other else { return false }
        return id == other.id && kind == other.kind && parent == other.parent && name == other.name
            && visibility == other.visibility && assetID == other.assetID
    }
}

struct WorkspaceFileTransfer {
    let source: WorkspaceEntry
    let move: Bool
    let rows: [WorkspaceRow]?

    init(source: WorkspaceEntry, move: Bool, rows: [WorkspaceRow]? = nil) {
        self.source = source
        self.move = move
        self.rows = rows
    }

    func pasteName(in entries: [WorkspaceEntry], parent: String?) -> String {
        let siblings = entries.lazy.filter { $0.parent == parent }
        guard siblings.contains(where: { $0.name == source.name }) else { return source.name }
        let ext = source.kind == .file ? (source.name as NSString).pathExtension : ""
        let suffix = ext.isEmpty ? "" : "." + ext
        let matching = siblings.filter { $0.name.hasSuffix(suffix) }
        let names = Set(matching.map { String($0.name.dropLast(suffix.count)).workspaceNameKey })
        var stem = String(source.name.dropLast(suffix.count))
        // Leave room for the suffix in the private document archive, without splitting a character.
        if source.isPrivateEntry {
            let reserved = " 복사 \(names.count + 1)".utf8.count
            while stem.utf8.count + reserved > 1024 { stem.removeLast() }
        }
        return WorkspaceStore.availableName(stem + " 복사", excluding: names) + suffix
    }

    static func parent(for destination: WorkspaceEntry?) -> String? {
        destination?.kind == .folder ? destination?.id : destination?.parent
    }

    private func validateDestination(_ destination: WorkspaceEntry?, in entries: [WorkspaceEntry]) throws {
        if let destination, !destination.matchesExplorerItem(entries.first { $0.id == destination.id }) {
            throw SidebarNameFailure.unavailable("붙여넣을 위치가 바뀌었습니다. 대상을 다시 선택해 주세요.")
        }
        guard let parent = Self.parent(for: destination) else { return }
        guard entries.contains(where: { $0.id == parent && $0.kind == .folder }) else {
            throw SidebarNameFailure.unavailable("붙여넣을 폴더를 다시 선택해 주세요.")
        }
        if source.kind == .folder {
            let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
            guard WorkspaceStore.allowsParent(parent, for: source.id, in: byID) else {
                throw SidebarNameFailure.unavailable("폴더를 자기 자신이나 하위 폴더로 옮길 수 없습니다.")
            }
        }
    }

    func apply(in store: WorkspaceStore, to destination: WorkspaceEntry?,
               moveEntry: (WorkspaceEntry, String, String?) throws -> Void) throws -> String {
        let parent = Self.parent(for: destination)
        let ordinary = try store.entries()
        let drafts = try store.draftEntries(among: ordinary)
        let entries = WorkspaceStore.mergingDrafts(drafts, into: ordinary)
        guard let current = entries.first(where: { $0.id == source.id }),
              current.kind == source.kind, current.isPrivateEntry == source.isPrivateEntry else {
            throw SidebarNameFailure.unavailable("원본 항목을 찾을 수 없습니다.")
        }
        try validateDestination(destination, in: entries)
        guard !move || source.matchesExplorerItem(current) else {
            throw SidebarNameFailure.unavailable("잘라낸 항목이 변경되었습니다. 다시 잘라내 주세요.")
        }
        // Resolve names against the destination at commit time. A shared backing folder
        // also reserves its ordinary name, even when the owner has renamed the private view.
        let occupied = source.isPrivateEntry ? entries : ordinary + drafts
        let name = pasteName(in: occupied, parent: parent)
        try WorkspaceStore.validateName(name, parent: parent, in: entries)
        if move {
            if let asset = current.assetID { _ = try store.assetURL(asset) }
            try moveEntry(current, name, parent)
            return current.id
        }
        switch source.kind {
        case .document:
            return try copyDocument(in: store, parent: parent, name: name)
        case .file:
            guard let asset = source.assetID else { throw WorkspaceStoreError.missingAsset }
            return try store.create(.file, name: name, parent: parent, assetID: asset).id
        case .folder:
            throw WorkspaceStoreError.invalidEntry
        }
    }
}
