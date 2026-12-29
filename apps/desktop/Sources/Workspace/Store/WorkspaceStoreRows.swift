import Foundation

extension WorkspaceStore {
    static func blankRow() -> WorkspaceRow {
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "")])
    }

    // Resolve by the row's primary key. A branch can move to a different document.
    func branchHeader(_ id: String) throws -> (documentID: String, row: WorkspaceRow)? {
        let records = try db.query("SELECT document_id,content FROM rows WHERE id=?", [id]) {
            try ($0.string(0), $0.string(1))
        }
        guard let (documentID, json) = records.first else { return nil }
        let content = try Self.decodeContent(json, using: JSONDecoder())
        return (documentID, WorkspaceRow(id: id, depth: 0, content: content))
    }

    private func storedRows(_ document: String) throws -> [StoredRow] {
        var previous: StoredRow?
        return try db.query("""
            SELECT id,parent_id,rank,content FROM rows
            WHERE document_id=? ORDER BY parent_id,rank
            """, [document]) {
            let row = try StoredRow($0)
            if let previous, previous.parent == row.parent, previous.rank == row.rank {
                throw WorkspaceStoreError.corrupt
            }
            previous = row
            return row
        }
    }

    private struct References: Equatable {
        var assets: Set<String> = []
        var links: Set<String> = []

        mutating func collect(_ parts: [WorkspacePart]) throws {
            var style = RowStyle.normal
            for (index, part) in parts.enumerated() {
                guard part.validInlineStyle, (part.width ?? 1) > 0,
                      part.type == .style || (part.style == nil && part.language == nil) else {
                    throw WorkspaceStoreError.invalidRows
                }
                switch part.type {
                case .style:
                    guard index == 0 else { throw WorkspaceStoreError.invalidRows }
                    style = try part.validatedStyle()
                case .text:
                    guard let text = part.text, part.fileID == nil, part.assetID == nil,
                          text.unicodeScalars.allSatisfy({ scalar in
                              switch scalar.value {
                              case 10: style == .code
                              case 0...8, 11...31, 127...159, 0x2028, 0x2029: false
                              default: true
                              }
                          }) else { throw WorkspaceStoreError.invalidRows }
                case .link:
                    guard let id = part.fileID, part.text == nil, part.assetID == nil,
                          UUID(uuidString: id) != nil else { throw WorkspaceStoreError.invalidRows }
                    links.insert(id)
                case .file, .audio, .image:
                    guard let id = part.assetID, part.text == nil, part.fileID == nil,
                          UUID(uuidString: id) != nil else { throw WorkspaceStoreError.invalidRows }
                    assets.insert(id)
                }
            }
        }
    }

    private func references(_ document: String) throws -> [String: References] {
        var result: [String: References] = [:]
        let values = try db.query("""
            SELECT a.row_id,a.asset_id,NULL FROM row_assets a JOIN rows r ON a.row_id=r.id
              JOIN assets b ON b.id=a.asset_id WHERE r.document_id=?
            UNION ALL
            SELECT f.row_id,NULL,f.file_id FROM row_links f JOIN rows r ON f.row_id=r.id
              JOIN entries e ON e.id=f.file_id WHERE r.document_id=? AND e.kind IN ('file','document')
            """, [document, document]) { try ($0.string(0), $0.optional(1), $0.optional(2)) }
        for (row, asset, file) in values {
            if let asset { result[row, default: References()].assets.insert(asset) }
            if let file { result[row, default: References()].links.insert(file) }
        }
        return result
    }

    private func revision(of document: String) throws -> Int64 {
        try db.one("SELECT revision FROM entries WHERE kind='document' AND id=?", [document]) { try $0.number(0) }
    }

    func load(_ id: String) throws -> WorkspaceSnapshot {
        try db.transaction(write: false) { try snapshot(id) }
    }

    func snapshot(_ id: String, collect: ((SyncRow) -> Void)? = nil) throws -> WorkspaceSnapshot {
        let revision = try revision(of: id)
        let records = try storedRows(id)
        guard revision > 0, !records.isEmpty else { throw WorkspaceStoreError.corrupt }
        let refs = try references(id)
        let scoped = try Self.hasDocumentScope(db) || isPrivateRepository
        var children: [String?: [StoredRow]] = [:]
        for record in records {
            children[record.parent, default: []].append(record)
        }
        // Walk iteratively. Any rows left outside this traversal have a missing parent or a cycle.
        var pending = children.removeValue(forKey: nil)?.reversed().map { ($0, 0) } ?? []
        let decoder = JSONDecoder()
        var rows: [WorkspaceRow] = []
        rows.reserveCapacity(records.count)
        while let (record, depth) = pending.popLast() {
            let content = try Self.decodeContent(record.json, using: decoder)
            var expected = References()
            try expected.collect(content)
            // Linked files and pages stay in the owner's workspace.
            if scoped { expected.links.removeAll() }
            guard expected == (refs[record.id] ?? References()) else { throw WorkspaceStoreError.corrupt }
            collect?(SyncRow(id: record.id, parent: record.parent, rank: record.rank, content: content))
            rows.append(WorkspaceRow(id: record.id, depth: depth, content: content))
            if let branch = children.removeValue(forKey: record.id) {
                for child in branch.reversed() { pending.append((child, depth + 1)) }
            }
        }
        guard children.isEmpty, rows.count == records.count else { throw WorkspaceStoreError.corrupt }
        return WorkspaceSnapshot(revision: revision, rows: rows)
    }

    private func updateReferences(_ id: String, _ references: References) throws {
        try db.run("DELETE FROM row_assets WHERE row_id=?", [id])
        try db.run("DELETE FROM row_links WHERE row_id=?", [id])
        for asset in references.assets {
            _ = try assetURL(asset)
            try db.run("INSERT INTO row_assets VALUES(?,?)", [id, asset])
        }
        if !references.links.isEmpty, try Self.hasDocumentScope(db) || isPrivateRepository { return }
        for file in references.links {
            guard try db.one("SELECT kind IN ('file','document') FROM entries WHERE id=?", [file],
                             { try $0.number(0) }) == 1 else {
                throw WorkspaceStoreError.invalidRows
            }
            try db.run("INSERT INTO row_links VALUES(?,?)", [id, file])
        }
    }

    // Incoming IDs may move between documents only after an explicit source removal.
    func applyRemoteRow(_ row: SyncRow, document: String) throws {
        var refs = References()
        try refs.collect(row.content)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = String(decoding: try encoder.encode(row.content), as: UTF8.self)
        try db.run("""
            INSERT INTO rows(id,document_id,parent_id,rank,content) VALUES(?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET parent_id=excluded.parent_id,
                rank=excluded.rank,content=excluded.content
            WHERE rows.document_id=excluded.document_id
            """, [row.id, document, row.parent, row.rank, json])
        guard db.changed() else { throw WorkspaceStoreError.conflict }
        try updateReferences(row.id, refs)
    }

    // Only called inside a transaction. An INSERT (never an upsert) cannot take
    // ownership of another document's row, even if an old undo stack refers to it.
    func writeRows(_ document: String, rows: [WorkspaceRow]) throws -> LocalEdit {
        guard !rows.isEmpty else { throw WorkspaceStoreError.invalidRows }
        var existing: [String: StoredRow] = [:]
        for record in try storedRows(document) { existing[record.id] = record }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var path: [String] = []
        var siblings: [String?: [Int]] = [:]
        var seen = Set<String>()
        for (index, row) in rows.enumerated() {
            guard UUID(uuidString: row.id) != nil, seen.insert(row.id).inserted,
                  (0...path.count).contains(row.depth) else { throw WorkspaceStoreError.invalidRows }
            path.removeLast(path.count - row.depth)
            siblings[path.last, default: []].append(index)
            path.append(row.id)
        }
        var layout = [(parent: String?, rank: String)](repeating: (nil, ""), count: rows.count)
        for (parent, indices) in siblings {
            let ranks = try existing.isEmpty ? indices.indices.map(RowRank.initial) : Self.siblingRanks(indices.map { index in
                guard let old = existing[rows[index].id], old.parent == parent else { return nil }
                return old.rank
            })
            for (index, rank) in zip(indices, ranks) { layout[index] = (parent, rank) }
        }
        var edit = LocalEdit(id: document)
        let shift = try WorkspaceSQL.Update(db, "UPDATE rows SET rank=? WHERE id=? AND document_id=?")
        for (row, location) in zip(rows, layout) {
            try writeRow(row, replacing: existing.removeValue(forKey: row.id), parent: location.parent,
                         rank: location.rank, encoder: encoder, edit: &edit, shift: shift)
        }
        for id in existing.keys { try db.run("DELETE FROM rows WHERE id=? AND document_id=?", [id, document]) }
        edit.removed = existing.keys.sorted()
        edit.previous.append(contentsOf: existing.values)
        return edit
    }

    private func writeRow(_ row: WorkspaceRow, replacing old: StoredRow?, parent: String?, rank: String,
                          encoder: JSONEncoder, edit: inout LocalEdit, shift: WorkspaceSQL.Update? = nil) throws {
        var refs = References()
        try refs.collect(row.content)
        let json = try Self.encodeContent(row.content, previous: old?.json, using: encoder)
        let contentChanged = old.map { !sameUTF8($0.json, json) } ?? true
        if let old {
            guard contentChanged || parent != old.parent || rank != old.rank else { return }
            edit.previous.append(old)
            if !contentChanged, parent == old.parent, let shift {
                try shift.run([rank, row.id, edit.id])
            } else {
                try db.run("UPDATE rows SET parent_id=?,rank=?,content=? WHERE id=? AND document_id=?",
                           [parent, rank, json, row.id, edit.id])
            }
        } else {
            try db.run("INSERT INTO rows(id,document_id,parent_id,rank,content) VALUES(?,?,?,?,?)",
                       [row.id, edit.id, parent, rank, json])
        }
        if contentChanged && (old != nil || !refs.assets.isEmpty || !refs.links.isEmpty) {
            try updateReferences(row.id, refs)
        }
        edit.rows.append(SyncRow(id: row.id, parent: parent, rank: rank, content: row.content))
        if let old, old.parent != parent || old.rank != rank { edit.layoutChanged = true }
    }

    func advance(_ id: String, _ current: Int64) throws -> Int64 {
        let (next, overflow) = current.addingReportingOverflow(1)
        guard !overflow else { throw WorkspaceStoreError.corrupt }
        try db.run("UPDATE entries SET revision=? WHERE id=?", [String(next), id])
        return next
    }

    func save(_ id: String, revision: Int64, rows: [WorkspaceRow]) throws -> Int64 {
        try save(WorkspaceSaveRequest(id: id, revision: revision, changes: .full(rows))).revision
    }

    func saveContent(_ id: String, revision: Int64, rows: [WorkspaceRow],
                     hints: [String: CRDTEditHint] = [:]) throws -> Int64 {
        try save(WorkspaceSaveRequest(id: id, revision: revision, changes: .content(rows, hints: hints))).revision
    }

    func save(_ id: String, revision: Int64, splice: WorkspaceSplice) throws -> Int64 {
        try save(WorkspaceSaveRequest(id: id, revision: revision, changes: .splice(splice))).revision
    }

    // A partial save must never insert, delete or reparent a row. Read its location under the revision lock.
    private func contentEdit(_ id: String, rows: [WorkspaceRow]) throws -> LocalEdit {
        var edit = LocalEdit(id: id)
        var seen = Set<String>()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        for row in rows {
            guard seen.insert(row.id).inserted else { throw WorkspaceStoreError.invalidRows }
            let old = try db.one("""
                SELECT id,parent_id,rank,content FROM rows WHERE document_id=? AND id=?
                """, [id, row.id], StoredRow.init)
            try writeRow(row, replacing: old, parent: old.parent, rank: old.rank,
                         encoder: encoder, edit: &edit)
        }
        assert(!edit.layoutChanged && edit.removed.isEmpty)
        return edit
    }

    private func changedRows(_ id: String, _ changes: WorkspaceSaveRequest.Changes) throws -> LocalEdit {
        switch changes {
        case .full(let rows):
            return try writeRows(id, rows: rows)
        case let .content(rows, hints):
            guard !rows.isEmpty else { throw WorkspaceStoreError.invalidRows }
            var edit = try contentEdit(id, rows: rows)
            edit.hints = hints
            return edit
        case .splice(let splice):
            var deleted: [StoredRow] = []
            guard let ranks = try spliceRanks(in: id, for: splice, deleted: &deleted) else {
                return try rewriteSplice(in: id, for: splice)
            }
            var edit = try contentEdit(id, rows: splice.updated)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            for (run, location) in zip(splice.runs, ranks) {
                for (row, rank) in zip(run.inserted, location.keys) {
                    guard UUID(uuidString: row.id) != nil else { throw WorkspaceStoreError.invalidRows }
                    try writeRow(row, replacing: nil, parent: location.parent, rank: rank,
                                 encoder: encoder, edit: &edit)
                }
            }
            edit.previous.append(contentsOf: deleted)
            edit.removed = deleted.map(\.id).sorted()
            return edit
        }
    }

    func save(_ request: WorkspaceSaveRequest, creating page: WorkspaceEntry? = nil) throws -> WorkspaceSaveResult {
        let id = request.id
        return try localWrite(creating: page) { edits in
            guard try revision(of: id) == request.revision else { throw WorkspaceStoreError.conflict }
            var edit = try changedRows(id, request.changes)
            guard !edit.rows.isEmpty || !edit.removed.isEmpty else {
                guard page == nil else { throw WorkspaceStoreError.invalidRows }
                return WorkspaceSaveResult(revision: request.revision, title: nil)
            }
            let title = try updatePageTitle(&edit)
            edits.append(edit)
            return try WorkspaceSaveResult(revision: advance(id, request.revision), title: title)
        }
    }
}
