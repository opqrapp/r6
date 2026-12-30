import Foundation

/// A location is authorized for one account and grant only. A document invitation
/// has its own workspace ID and cannot reveal the parent path.
struct FindSource: Sendable {
    struct Copy: Sendable, Equatable {
        let url: URL
        let localID: String
        let binding: SyncBinding?
    }

    struct Editing: Sendable {
        let content: WorkspaceContent.Export
        let rows: OutlineRows
        var isPrivateTab = false
    }

    let id: String
    let title: String
    let documentID: String?
    let copy: Copy?
    let endpoint: SyncEndpoint?
    var includeTitles = false

    func paths(_ entries: [WorkspaceEntry]) throws -> [String: String] {
        try WorkspaceStore.validateTree(entries)
        let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        var paths = [String: String]()
        for entry in entries where entry.kind == .document {
            if let documentID, documentID != entry.id { continue }
            var parts = [entry.name]
            var remaining = 1024
            var parent = entry.parent
            // Keep an unusually deep folder hierarchy from multiplying the size of the index.
            while documentID == nil, let id = parent, let item = byID[id] {
                if parts.count >= 32 || item.name.utf8.count > remaining { parts.append("…"); break }
                remaining -= item.name.utf8.count
                parts.append(item.name)
                parent = item.parent
            }
            paths[entry.id] = ([title] + parts.reversed()).joined(separator: " › ")
        }
        return paths
    }

    func local(editing: [String: Editing]?) async throws -> FindSnapshot {
        guard let copy else { return FindSnapshot() }
        let store = try WorkspaceStore(url: copy.url, create: false, readOnly: true)
        return try store.db.transaction(write: false) {
            let log = try CommentStore(store)
            guard store.id == copy.localID, log.binding == copy.binding,
                  log.binding?.account?.documentID == documentID else { throw AccountError.notFound }
            var result = FindSnapshot()
            if !log.isLocal {
                result.version = try .init(rows: store.syncCursor(), comments: log.cursor())
                result.pendingDocuments = Set(try store.db.query("SELECT DISTINCT entry FROM sync_pending") {
                    try $0.string(0)
                })
                result.pendingMessages = try log.unpublishedMessages()
            }
            let entries = try store.entries()
            let visible = try entries + store.personalDocuments(among: entries)
            let paths = try paths(visible)
            var headings = FindRowHeadings()
            for entry in entries where entry.kind == .document {
                try Task.checkCancellation()
                guard let path = paths[entry.id] else { continue }
                if includeTitles { result.appendTitle(entry.name, in: id, document: entry.id, path: path) }
                let rows: [WorkspaceRow]
                if let editing = editing?[entry.id], !editing.isPrivateTab {
                    rows = try editing.content.rows(editing.rows)
                    result.pendingDocuments.insert(entry.id)
                } else {
                    rows = try store.snapshot(entry.id).rows
                }
                try result.append(rows, in: id, document: entry.id, path: path, headings: &headings)
            }
            for thread in try log.threads() {
                try Task.checkCancellation()
                guard let path = paths[thread.documentID] else { continue }
                let anchor = thread.anchor.displayAnchor.segments.first.map { FindItem.Anchor(row: $0.rowID, offset: $0.start) }
                for message in thread.messages where !message.deleted && !message.detachedEdit {
                    result.append(message.body, message: message.id, thread: thread.id, in: id,
                                  document: thread.documentID, path: path, anchor: anchor)
                }
            }
            let documents = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.name) })
            try headings.apply(to: &result.items, documents: documents)
            if documentID == nil, let personal = try store.existingPrivateTabStore() {
                result.privateTabs = try privateTabs(in: personal, editing: editing, paths: paths,
                                                      excluding: Set(documents.keys))
            }
            return result
        }
    }
}

struct FindSnapshot: Sendable {
    struct Version: Equatable, Sendable {
        let rows: Int64
        let comments: Int64
    }

    var items: [FindItem] = []
    var version: Version?
    var pendingDocuments: Set<String> = []
    var pendingMessages: Set<String> = []
    var privateTabs = [String: FindPrivateTab]()

    mutating func appendTitle(_ name: String, in workspace: String, document: String, path: String) {
        let id = FindItem.ID(workspaceID: workspace, documentID: document, target: .title)
        items.append(FindItem(id: id, path: path, text: name, documentTitle: name))
    }

    mutating func append(_ rows: [WorkspaceRow], in workspace: String, document: String,
                         path: String, headings: inout FindRowHeadings) throws {
        var ancestors: [String] = []
        for row in rows {
            try Task.checkCancellation()
            guard (0...ancestors.count).contains(row.depth) else { throw WorkspaceStoreError.invalidRows }
            ancestors.removeSubrange(row.depth...)
            guard headings.insert(row.id, in: document, parent: ancestors.last, title: row.navigationTitle) else {
                throw WorkspaceStoreError.invalidRows
            }
            ancestors.append(row.id)
            append(row, in: workspace, document: document, path: path)
        }
    }

    mutating func append(_ body: String, message: String, thread: String, in workspace: String,
                         document: String, path: String, anchor: FindItem.Anchor?) {
        let target = FindItem.Target.comment(thread: thread, message: message)
        let id = FindItem.ID(workspaceID: workspace, documentID: document, target: target)
        items.append(FindItem(id: id, path: path, text: body, anchor: anchor))
    }

    mutating func append(_ row: WorkspaceRow, in workspace: String, document: String, path: String) {
        func add(_ text: String?, _ target: FindItem.Target) {
            guard let text, !text.isEmpty else { return }
            let id = FindItem.ID(workspaceID: workspace, documentID: document, target: target)
            items.append(FindItem(id: id, path: path, text: text))
        }
        var text = ""
        var offset = 0
        for part in row.content where part.type != .style {
            if part.type == .text {
                text += part.text ?? ""
                continue
            }
            add(text, .row(id: row.id, offset: offset))
            offset += text.utf16.count
            text = ""
            add(part.name, .attachment(row: row.id, offset: offset, caption: false))
            if part.caption != part.name {
                add(part.caption, .attachment(row: row.id, offset: offset, caption: true))
            }
            offset += 1
        }
        add(text, .row(id: row.id, offset: offset))
    }

    // Unsent deletions must hide a remote result just as an unsent edit replaces one.
    func merging(_ remote: FindSnapshot?) -> [FindItem] {
        var result = workspaceItems(remote)
        guard !privateTabs.isEmpty else { return result }
        // Promotion keeps row IDs. Never show a second occurrence from an older private snapshot.
        let published = Set(result.lazy.map { $0.id.documentID })
        for id in privateTabs.keys.sorted() where !published.contains(id) {
            if let tab = privateTabs[id] { result.append(contentsOf: tab.items) }
        }
        return result
    }

    private func workspaceItems(_ remote: FindSnapshot?) -> [FindItem] {
        guard let remote, let received = remote.version else { return items }
        guard let version else { return remote.items }
        func useLocal(_ item: FindItem) -> Bool {
            switch item.id.target {
            case .comment(_, let message):
                return version.comments >= received.comments || pendingMessages.contains(message)
            case .title, .row, .attachment:
                return version.rows >= received.rows || pendingDocuments.contains(item.id.documentID)
            }
        }
        return items.filter(useLocal) + remote.items.filter { !useLocal($0) }
    }
}
