import Foundation

// Only a random marker reaches the system clipboard. Keep captured rows in
// this account's active workspace until the clipboard is replaced or consumed.
struct DesktopClipboard {
    struct Item {
        let entry: WorkspaceEntry
        let rows: [WorkspaceRow]?
    }

    let store: String
    let marker: UUID
    let move: Bool
    let items: [Item]

    func validate(_ entries: [WorkspaceEntry], parent: String?) throws {
        let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        for item in items {
            let source = item.entry
            if !move { try source.kind.validateCreation(atRoot: parent == nil) }
            guard let now = byID[source.id], now.kind == source.kind, now.visibility == source.visibility,
                  now.assetID == source.assetID, !move || (now.name == source.name && now.parent == source.parent)
            else { throw WorkspaceIssue("원본 항목이 바뀌었습니다. 다시 선택해 주세요.") }
            guard WorkspaceStore.allowsParent(parent, for: source.id, in: byID) else {
                throw WorkspaceIssue("컬렉션을 자기 자신이나 하위 컬렉션으로 옮길 수 없습니다.")
            }
        }
    }

    static func name(_ entry: WorkspaceEntry, among names: Set<String>) -> String {
        guard names.contains(entry.name.workspaceNameKey) else { return entry.name }
        let ext = entry.kind == .file ? (entry.name as NSString).pathExtension : ""
        let suffix = ext.isEmpty ? "" : "." + ext
        let stem = String(entry.name.dropLast(suffix.count))
        let bare = Set(names.filter { $0.hasSuffix(suffix.workspaceNameKey) }.map { String($0.dropLast(suffix.count)) })
        return WorkspaceStore.availableName(stem + " 복사", excluding: bare) + suffix
    }

    // Use one durable edit for a multiple selection, including its sync outbox.
    // Validation and name allocation run inside the same SQLite transaction.
    func pasteOrdinary(in store: WorkspaceStore, parent: String?) throws -> [String] {
        try store.localWrite(parent: parent) { edits in
            let entries = try store.explorerEntries()
            try validate(entries, parent: parent)
            var names = Set(entries.lazy.filter { $0.parent == parent }.map { $0.name.workspaceNameKey })
            var result = [String]()
            for item in items {
                let source = item.entry
                if move && source.parent == parent { result.append(source.id); continue }
                let name = Self.name(source, among: names)
                try WorkspaceStore.validateName(name, parent: parent, in: entries)
                names.insert(name.workspaceNameKey)
                if let asset = source.assetID { _ = try store.assetURL(asset) }
                if move {
                    try store.db.run("UPDATE entries SET name=?,parent=? WHERE id=?", [name, parent, source.id])
                    guard store.db.changed() else { throw WorkspaceStoreError.conflict }
                    edits.append(WorkspaceStore.LocalEdit(id: source.id, previousEntry: (source.name, source.parent)))
                    result.append(source.id)
                } else {
                    let entry = WorkspaceEntry(id: UUID().uuidString, parent: parent, name: name, kind: source.kind,
                                               revision: source.kind == .document ? 1 : 0, assetID: source.assetID)
                    let rows = item.rows?.map { WorkspaceRow(depth: $0.depth, content: $0.content) }
                    edits.append(try store.insert(entry, rows: rows))
                    result.append(entry.id)
                }
            }
            return result
        }
    }
}

extension DesktopService {
    private struct ClipboardSelection: Decodable {
        let items: [UInt64]
        let marker: String
    }

    private func captureFiles(_ request: ClipboardSelection, move: Bool, store: WorkspaceStore) throws -> DesktopClipboard {
        guard let marker = UUID(uuidString: request.marker), !request.items.isEmpty,
              request.items.count <= SyncOperation.maxEntries, Set(request.items).count == request.items.count else {
            throw WorkspaceStoreError.invalidEntry
        }
        let entries = try store.explorerEntries()
        let index = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        let selected = try request.items.map { id -> WorkspaceEntry in
            guard let key = tabs.keys[id], let item = index[key] else { throw WorkspaceStoreError.invalidEntry }
            return item
        }
        let ids = Set(selected.map(\.id))
        var results = [DesktopClipboard.Item]()
        for entry in selected {
            // Moving an ancestor already moves every selected descendant.
            var ancestor = entry.parent
            for _ in 0..<entries.count {
                guard let id = ancestor, !ids.contains(id) else { break }
                ancestor = index[id]?.parent
            }
            if let ancestor {
                guard ids.contains(ancestor) else { throw WorkspaceStoreError.corrupt }
                continue
            }
            if let opened = documents[entry.id], opened.revision != entry.revision { throw WorkspaceStoreError.conflict }
            let rows = try entry.kind == .document && !move ? documentStore(entry).load(entry.id).rows : nil
            results.append(.init(entry: entry, rows: rows))
        }
        return DesktopClipboard(store: store.id, marker: marker, move: move, items: results)
    }

    private func pastePrivate(_ clip: DesktopClipboard, in store: WorkspaceStore, parent: String?) throws -> [String] {
        let item = clip.items[0]
        let source = item.entry
        let entries = try store.explorerEntries()
        try clip.validate(entries, parent: parent)
        if clip.move && source.parent == parent { return [source.id] }
        let names = Set(entries.lazy.filter { $0.parent == parent }.map { $0.name.workspaceNameKey })
        let name = DesktopClipboard.name(source, among: names)
        let result: String
        if clip.move {
            if let revision = try store.updateDraft(source.id, name: name, parent: parent) {
                documents[source.id]?.revision = revision
            }
            result = source.id
        } else {
            let rows = item.rows?.map { WorkspaceRow(depth: $0.depth, content: $0.content) }
            result = try store.createDraft(name: name, parent: parent, rows: rows, saved: true).id
        }
        privateSpace?.privateSync.wake()
        return [result]
    }

    func explorerClipboard(_ op: UInt64, destination: UInt64, data: Data) throws -> Data {
        if op == 64 { fileClipboard = nil; return Data() }
        let store = try requireStore(organize: true)
        guard try !WorkspaceStore.hasDocumentScope(store.db) else { throw AccountError.rejected(403) }
        if op == 61 || op == 62 {
            let input = try JSONDecoder().decode(ClipboardSelection.self, from: data)
            fileClipboard = try captureFiles(input, move: op == 62, store: store)
            return Data()
        }
        let clip: DesktopClipboard
        if op == 63 {
            guard let captured = fileClipboard,
                  try UUID(uuidString: decoded(data)) == captured.marker else {
                throw WorkspaceIssue("이 공간에서 항목을 다시 복사하세요.")
            }
            if captured.store != store.id { return Data("review".utf8) }
            clip = captured
        } else {
            let ids = try JSONDecoder().decode([UInt64].self, from: data)
            let input = ClipboardSelection(items: ids, marker: UUID().uuidString)
            clip = try captureFiles(input, move: op == 65, store: store)
        }
        // Cross-workspace transfers expand whole trees and handle private
        // ledgers in the review flow. Never insert a partial tree locally.
        if !clip.move && clip.items.contains(where: { $0.entry.kind == .folder }) {
            throw WorkspaceIssue("같은 공간의 컬렉션은 오려두기로 이동할 수 있습니다.")
        }
        if clip.items.count > 1 && clip.items.contains(where: { $0.entry.isPrivateEntry }) {
            throw WorkspaceIssue("같은 공간의 개인 문서는 한 번에 하나씩 붙여넣을 수 있습니다.")
        }
        let target = try destination == 0 ? nil : entry(destination)
        let parent = target?.kind == .folder ? target?.id : target?.parent
        guard let first = clip.items.first else { throw WorkspaceStoreError.invalidEntry }
        let result = try first.entry.isPrivateEntry ? pastePrivate(clip, in: store, parent: parent)
            : clip.pasteOrdinary(in: store, parent: parent)
        if op == 63 && clip.move { fileClipboard = nil }
        return try JSONEncoder().encode(result.map(number))
    }
}
