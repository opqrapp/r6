import Foundation

extension WorkspaceEntry.Kind {
    func validateCreation(atRoot: Bool) throws {
        switch (self, atRoot) {
        case (.folder, true), (.document, false): return
        case (.folder, false): throw WorkspaceIssue("컬렉션은 워크스페이스 최상위에만 만들 수 있습니다.")
        case (.document, true): throw WorkspaceIssue("문서를 만들 컬렉션을 선택해 주세요.")
        case (.file, _): throw WorkspaceIssue("파일은 문서 안에 첨부해 주세요.")
        }
    }
}

// WorkspaceContent preserves the original UUIDs and typed parts behind attachment
// tokens. Each open document keeps its own token table and SQLite revision.
@MainActor
final class DesktopDocument {
    let content = WorkspaceContent()
    var session: UInt64 = 0
    var pictures = [UInt32: DesktopPicture]()
    var revision: Int64
    private(set) var excerpts: [String]

    // Only inspect already loaded rows. Never include attachment metadata or link destinations.
    static func previewLines(_ rows: [WorkspaceRow]) -> [String] {
        rows.prefix(4).compactMap { row in
            var line = ""
            for part in row.content.prefix(16) where part.type == .text {
                guard let text = part.text else { continue }
                line += String(decoding: text.utf8.prefix(512), as: UTF8.self)
                if line.utf8.count >= 512 { break }
            }
            let first = line.prefix { !$0.isNewline }.trimmingCharacters(in: .whitespaces)
            return first.isEmpty ? nil : String(first.prefix(64))
        }
    }

    func excerpt(for item: WorkspaceEntry, excluding title: String? = nil) -> String? {
        guard revision == item.revision, item.kind == .document else { return nil }
        return excerpts.first { $0 != item.name && $0 != title }
    }

    private(set) var tree: Outline
    private var encoded: Data?

    // The Blood scene already has the current text. Only a consumer asking
    // for a full file pays for serialization after a one-row save.
    var bytes: Data {
        get throws {
            if let encoded { return encoded }
            let data = try tree.data()
            encoded = data
            return data
        }
    }

    init(_ snapshot: WorkspaceSnapshot) throws {
        revision = snapshot.revision
        excerpts = Self.previewLines(snapshot.rows)
        tree = try content.load(snapshot.rows)
    }

    func install(_ tree: Outline, bytes: Data?, revision: Int64) {
        self.tree = tree
        let export = content.export
        excerpts = Self.previewLines(tree.rows.prefix(4).compactMap { try? export.row($0) })
        encoded = bytes
        self.revision = revision
    }

    func save(_ data: Data, id: String, in store: WorkspaceStore) throws {
        let staged = try prepareSave(data, id: id, row: nil)
        let receipt = try store.save(staged.request)
        publish(staged, revision: receipt.revision)
    }
}

extension DesktopService {
    func documentStore(_ item: WorkspaceEntry, write: Bool = false) throws -> WorkspaceStore {
        guard item.kind == .document else { throw WorkspaceStoreError.invalidEntry }
        let store = try requireStore(write: write)
        return try item.isPrivateEntry ? store.privateTabStore() : store
    }

    func openDocument(_ id: UInt64, reload: Bool) throws -> Data {
        let item = try entry(id)
        let store = try documentStore(item)
        if !reload, let existing = documents[item.id] {
            guard existing.revision == item.revision else { throw WorkspaceStoreError.conflict }
            selected = id
            return try existing.bytes
        }
        let document = try DesktopDocument(store.load(item.id))
        let bytes = try document.bytes
        documents[item.id] = document
        selected = id
        return bytes
    }

    private struct Catalog: Encodable {
        let workspace: String
        let selected: UInt64
        let entries: [DesktopExplorerItem]
        let welcome: Bool
        let starterCompany: UInt64
        let activeSpace: UInt64
        let spaces: [DesktopSpace]
        let synced: Bool
        let account: String
        let badge: DesktopBadge
    }

    private func matches(_ item: WorkspaceEntry, _ query: String) throws -> Bool {
        if query.isEmpty || item.name.localizedStandardContains(query) { return true }
        guard item.kind == .document else { return false }
        let snapshot = try documentStore(item).load(item.id)
        for row in snapshot.rows {
            let text = row.content.compactMap { $0.text ?? $0.caption ?? $0.name }.joined()
            if text.localizedStandardContains(query) { return true }
        }
        return false
    }

    func catalog(selected target: UInt64 = 0, query: String = "") throws -> Data {
        let store = try requireStore()
        let entries = try store.explorerEntries()
        let welcome = WorkspaceStore.welcomeOrder(entries)
        let source = welcome ?? entries.sorted(by: DesktopExplorerItem.ordered)
        var items = [DesktopExplorerItem]()
        var visiblePrivate = [UInt64: WorkspaceEntry]()
        for item in source where try matches(item, query) {
            var entry = DesktopExplorerItem(item, number: number)
            #if !R6_RELEASE
            entry.heading = store.findExampleTitles?[item.id] ?? ""
            #endif
            if let loaded = documents[item.id] {
                entry.excerpt = loaded.excerpt(for: item, excluding: entry.heading)
            }
            if item.isPrivateEntry && item.kind == .document { visiblePrivate[entry.id] = item }
            items.append(entry)
        }
        if query.isEmpty {
            tabs.visiblePrivateDocuments = visiblePrivate
            if target != 0 { selected = target }
            if !items.contains(where: { $0.id == selected && $0.kind == 1 }) {
                selected = items.first(where: { $0.kind == 1 })?.id ?? 0
            }
            changed = false
        }
        if query.isEmpty, let library {
            for cached in background.values {
                try cached.validate(in: library)
                let space = cached.workspace.store
                cached.invalidated = false
                let label = library.displayName(for: space.url) ?? space.name
                for item in try space.explorerEntries() where cached.tabs.documents[item.id] != nil {
                    guard let id = cached.tabs.identifiers[item.id] else { continue }
                    items.append(DesktopExplorerItem(id: id, name: item.name + " · " + label,
                                                     visibility: item.visibility))
                }
            }
        }
        var name = library?.displayName(for: store.url) ?? store.name
        #if !R6_RELEASE
        if exampleHost != nil { name = "검색 예시 · " + name }
        #endif
        let account = library?.profile.email ?? ""
        let spaces = spaceCatalog()
        return try JSONEncoder().encode(Catalog(workspace: name, selected: selected, entries: items,
                                                welcome: welcome != nil, starterCompany: spaces.starterCompany,
                                                activeSpace: spaces.active, spaces: spaces.rows,
                                                synced: store.syncBinding() != nil, account: account,
                                                badge: DesktopBadge(library)))
    }

    private func folder(_ number: UInt64) throws -> WorkspaceEntry? {
        guard number != 0 else { return nil }
        let item = try entry(number)
        guard item.kind == .folder else { throw WorkspaceStoreError.invalidEntry }
        return item
    }

    func modify(_ op: UInt64, id: UInt64, parent: UInt64, data: Data, copy: Data? = nil) throws -> Data {
        let store = try requireStore(organize: true)
        guard try !WorkspaceStore.hasDocumentScope(store.db) else { throw AccountError.rejected(403) }
        if op == 5 { try WorkspaceEntry.Kind.folder.validateCreation(atRoot: parent == 0) }
        // A conflict snapshot must remain recoverable beside its original document.
        if op == 4 || op == 12 || (op == 8 && copy == nil) {
            try WorkspaceEntry.Kind.document.validateCreation(atRoot: parent == 0)
        }
        let all = try store.explorerEntries()
        let source = try (6...8).contains(op) ? entry(id) : nil
        let destination: WorkspaceEntry?
        if let source, op == 6 {
            destination = all.first { $0.id == source.parent }
        } else {
            destination = try folder(parent)
        }
        let owner = destination?.id
        let text = try decoded(data)
        let names = Set(all.lazy.filter { $0.parent == owner }.map { $0.name.workspaceNameKey })
        let name: String
        switch op {
        case 4 where text.isEmpty:
            // At most N occupied sibling names can rule out N candidates.
            var index = 1
            while names.contains("제목 없음 \(index)") { index += 1 }
            name = "제목 없음 \(index)"
        case 7: name = source?.name ?? ""
        case 8: name = text.isEmpty ? WorkspaceStore.availableName((source?.name ?? "") + " 사본", excluding: names) : text
        case 9:
            throw WorkspaceIssue("파일은 문서 안에 첨부해 주세요.")
        case 12:
            let base = text.hasPrefix("/") ? URL(fileURLWithPath: text).deletingPathExtension().lastPathComponent : "가져온 개요"
            name = WorkspaceStore.availableName(base, excluding: names)
        default: name = text
        }
        let updating = op == 6 || op == 7
        try WorkspaceStore.validateName(name, parent: owner, excluding: updating ? source?.id : nil, in: all)
        if updating, let source {
            if source.isPrivateEntry {
                if let opened = documents[source.id], opened.revision != source.revision {
                    throw WorkspaceStoreError.conflict
                }
                if let revision = try store.updateDraft(source.id, name: name, parent: owner) {
                    documents[source.id]?.revision = revision
                }
                privateSpace?.privateSync.wake()
            } else {
                try store.update(source.id, name: name, parent: owner)
            }
            return try catalog()
        }
        if op == 5 {
            _ = try store.create(.folder, name: name, parent: owner)
            return try catalog()
        }

        var rows: [WorkspaceRow]?
        if op == 12 {
            let input: Data
            if text.hasPrefix("/") {
                let url = URL(fileURLWithPath: text)
                guard !text.utf8.contains(0), url.pathExtension.lowercased() == "r6" else {
                    throw WorkspaceStoreError.invalidEntry
                }
                input = try Standalone.read(url)
            } else { input = data }
            rows = try Outline(data: input).rows.map {
                WorkspaceRow(row: $0, parts: [.init(type: .text, text: $0.storedText)])
            }
        } else if op == 8, let source {
            let original: [WorkspaceRow]
            if let copy {
                // A conflicting snapshot cannot be reloaded first. The live token
                // table still describes the local unsaved edits and attachments.
                guard source.parent == owner, let content = documents[source.id]?.content else {
                    throw WorkspaceStoreError.invalidEntry
                }
                let ids = content.ids
                defer { content.ids = ids }
                let tree = try Outline(data: copy)
                content.updateIDs(tree.rows)
                original = try content.rows(tree.rows)
            } else {
                original = try documentStore(source).load(source.id).rows
            }
            rows = original.map { WorkspaceRow(depth: $0.depth, content: $0.content) }
        }
        let created: WorkspaceEntry
        if source?.isPrivateEntry ?? (destination?.isPrivateEntry == true) {
            created = try store.createDraft(name: name, parent: owner, rows: rows,
                                            saved: true)
        } else {
            created = try store.create(.document, name: name, parent: owner, rows: rows)
        }
        if created.isPrivateEntry { privateSpace?.privateSync.wake() }
        return try catalog(selected: number(created.id))
    }

    // External viewers must not be able to modify the immutable store object.
    func fileCopy(_ id: UInt64) throws -> Data {
        let store = try requireStore()
        let item = try entry(id)
        guard item.kind == .file, let asset = item.assetID else { throw WorkspaceStoreError.invalidEntry }
        let origin = AttachmentOrigin(item: item, asset: asset, session: 0, scalar: 0)
        return try preview(origin, name: item.name, store: store)
    }
}
