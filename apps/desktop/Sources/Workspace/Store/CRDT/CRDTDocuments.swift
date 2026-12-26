import Foundation

struct ReplicaRow: Equatable {
    let document: String
    let row: SyncRow

    private var placement: (String, String, String) { (document, row.parent ?? "", row.rank) }

    static func join(base: Self?, local: Self?, peer: Self?) throws -> Self? {
        if peer == base { return local }
        if local == base || local == peer { return peer }
        // A deletion removes the version it observed. An independently edited
        // row survives, and two concurrent deletions remove the row only once.
        guard let local else { return peer }
        guard let peer else { return local }
        guard let base else {
            // Undo can reintroduce an ID that a concurrent edit already saved.
            guard local.document == peer.document else { throw WorkspaceStoreError.conflict }
            return peer
        }
        let location: Self
        if local.placement == base.placement { location = peer }
        else if peer.placement == base.placement { location = local }
        else { location = local.placement > peer.placement ? local : peer }

        let merged = try CRDTMerge.body(base: base.row, local: local.row, peer: peer.row)
        return Self(document: location.document,
                    row: SyncRow(id: base.row.id, parent: location.row.parent, rank: location.row.rank,
                                 content: merged.content, crdt: merged.spans))
    }
}

// A writer predating CRDTs resets IDs to the visible scalar indices. Express
// every pending predecessor in that same coordinate system, including later
// offline edits, so another modern writer will recognize the surviving IDs.
enum LegacyOrigin {
    case reset
    case translated(SyncRow)

    func translate(base: inout ReplicaRow?, local: inout ReplicaRow?, peer: ReplicaRow?) throws -> Self? {
        guard let old = base, let peer else { return nil }
        let prior: SyncRow
        switch self {
        case .reset: prior = try old.row.edited(from: peer.row)
        case .translated(let row): prior = row
        }
        base = ReplicaRow(document: old.document, row: prior)
        guard let edit = local else { return nil }
        let next = try edit.row.edited(from: prior)
        local = ReplicaRow(document: edit.document, row: next)
        return .translated(next)
    }
}

struct ReplicaDocument {
    var previous: [String: SyncRow] = [:]
    var updated: [String: SyncRow] = [:]
    var structural = false

    var removed: [String] { previous.keys.filter { updated[$0] == nil }.sorted() }
    var inserted: [String] { updated.keys.filter { previous[$0] == nil }.sorted() }
}

extension WorkspaceStore {
    private func replicas(_ changes: [SyncChange], wire: Bool) throws -> [String: ReplicaRow] {
        var mapped: [String: String] = [:]
        func resolve(_ hash: String) throws -> String {
            if let id = mapped[hash] { return id }
            let id = try db.one("SELECT id FROM assets WHERE hash=?", [hash]) { try $0.string(0) }
            mapped[hash] = id
            return id
        }
        var result: [String: ReplicaRow] = [:]
        for change in changes {
            for row in change.rows {
                var parts = row.content
                if wire {
                    for index in parts.indices {
                        parts[index].assetID = try parts[index].assetID.map(resolve)
                    }
                }
                guard result[row.id] == nil else { throw WorkspaceStoreError.corrupt }
                let resolved = SyncRow(id: row.id, parent: row.parent, rank: row.rank, content: parts, crdt: row.crdt)
                result[row.id] = ReplicaRow(document: change.id, row: resolved)
            }
        }
        return result
    }

    func currentReplica(_ id: String) throws -> ReplicaRow? {
        let item = try db.query("SELECT id,parent_id,rank,content,document_id FROM rows WHERE id=?", [id]) {
            try (StoredRow($0), $0.string(4))
        }.first
        guard let (record, document) = item else { return nil }
        return try ReplicaRow(document: document, row: record.syncRow(in: self))
    }

    func mergeDocuments(previous: [SyncChange], local: [SyncChange], allowed: Set<String>,
                        origins: inout [String: LegacyOrigin], boundary: inout SyncRowBoundary?,
                        remap: ((String) -> String)?) throws -> (changes: [SyncChange], previous: [SyncChange]) {
        var base = try replicas(previous, wire: false)
        var mine = try replicas(local, wire: true)
        var rekey: String?
        boundary = try boundary?.movePeerBoundary(base: &base, mine: &mine, in: self, rekey: &rekey)
        if let remap {
            base = try base.mappingRowIDs(remap)
            mine = try mine.mappingRowIDs(remap)
        }
        try moveLocalBoundary(base: &base, mine: &mine)
        var documents: [String: ReplicaDocument] = [:]
        for change in local { documents[change.id] = ReplicaDocument() }
        for id in Set(base.keys).union(mine.keys) {
            let peer = try currentReplica(id)
            var before = base[id]
            var edit = mine[id]
            if let origin = origins[id] {
                origins[id] = try origin.translate(base: &before, local: &edit, peer: peer)
            }
            let next = try ReplicaRow.join(base: before, local: edit, peer: peer)
            guard next != peer else { continue }
            let moved = peer?.document != next?.document || peer?.row.parent != next?.row.parent ||
                peer?.row.rank != next?.row.rank
            if let peer {
                documents[peer.document, default: ReplicaDocument()].previous[id] = peer.row
                if moved { documents[peer.document]?.structural = true }
            }
            if let next {
                documents[next.document, default: ReplicaDocument()].updated[id] = next.row
                if moved { documents[next.document]?.structural = true }
            }
        }
        if let rekey { origins[rekey] = .reset }
        guard allowed.isSuperset(of: documents.keys) else { throw WorkspaceStoreError.conflict }

        // The server applies a transfer's source deletion before its insertion.
        let removed = Set(documents.values.flatMap(\.removed))
        let ordered = documents.sorted { a, b in
            let left = removed.isDisjoint(with: a.value.inserted)
            let right = removed.isDisjoint(with: b.value.inserted)
            return left == right ? a.key < b.key : left
        }
        var before: [SyncChange] = []
        var after: [SyncChange] = []
        for (id, draft) in ordered {
            var document = draft
            if draft.structural { try repairLayout(in: id, changes: &document) }
            let (name, parent) = try db.one("SELECT name,parent FROM entries WHERE id=? AND kind='document'", [id]) {
                try ($0.string(0), $0.optional(1))
            }
            guard let version = try syncVersion(id) else { throw WorkspaceStoreError.conflict }
            var nextName = name
            var nextParent = parent
            if let old = previous.first(where: { $0.id == id }), let edit = local.first(where: { $0.id == id }) {
                if edit.name != old.name { nextName = old.name == name ? edit.name : max(edit.name, name) }
                if edit.parent != old.parent, parent == old.parent || (edit.parent ?? "") > (parent ?? "") {
                    nextParent = edit.parent
                }
            }
            let prior = document.previous.values.sorted { $0.id < $1.id }
            var rows = document.updated.values.sorted { $0.id < $1.id }
            // A third offline writer must recognize the break even after replay.
            if documents.count == 1, let boundary = try SyncRowBoundary.recorded(previous: prior, updated: rows) {
                let ids = boundary.ids
                rows = ids.compactMap { document.updated[$0] } + rows.filter { !ids.contains($0.id) }
            }
            before.append(SyncChange(id: id, base: version, kind: "document", parent: parent, name: name,
                                     asset: nil, rows: prior,
                                     removed: document.inserted))
            after.append(SyncChange(id: id, base: version, kind: "document", parent: nextParent, name: nextName,
                                    asset: nil, rows: rows,
                                    removed: document.removed))
        }
        return (after, before)
    }
}
