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
        let content = try JSONDecoder().decode([WorkspacePart].self, from: Data(json.utf8))
        return (documentID, WorkspaceRow(id: id, depth: 0, content: content))
    }

    private struct StoredRow {
        let id: String
        let parent: String?
        let position: Int
        let json: String
    }

    private func storedRows(_ document: String) throws -> [StoredRow] {
        try db.query("""
            SELECT id,parent_id,position,content FROM rows
            WHERE document_id=? ORDER BY parent_id,position
            """, [document]) { row in
            let id = try row.string(0)
            guard UUID(uuidString: id) != nil, let position = try Int(exactly: row.number(2)) else {
                throw WorkspaceStoreError.corrupt
            }
            return try StoredRow(id: id, parent: row.optional(1), position: position, json: row.string(3))
        }
    }

    private struct References: Equatable {
        var assets: Set<String> = []
        var links: Set<String> = []

        mutating func collect(_ parts: [WorkspacePart]) throws {
            var style = RowStyle.normal
            for (index, part) in parts.enumerated() {
                guard (part.width ?? 1) > 0, part.type == .style || (part.style == nil && part.language == nil) else {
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
              JOIN entries e ON e.id=f.file_id WHERE r.document_id=? AND e.kind='file'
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
        var children: [String?: [StoredRow]] = [:]
        for record in records {
            guard children[record.parent, default: []].count == record.position else {
                throw WorkspaceStoreError.corrupt
            }
            children[record.parent, default: []].append(record)
        }
        // Walk iteratively. Any rows left outside this traversal have a missing parent or a cycle.
        var pending = children.removeValue(forKey: nil)?.reversed().map { ($0, 0) } ?? []
        let decoder = JSONDecoder()
        var rows: [WorkspaceRow] = []
        rows.reserveCapacity(records.count)
        while let (record, depth) = pending.popLast() {
            let content = try decoder.decode([WorkspacePart].self, from: Data(record.json.utf8))
            var expected = References()
            try expected.collect(content)
            guard expected == (refs[record.id] ?? References()) else { throw WorkspaceStoreError.corrupt }
            collect?(SyncRow(id: record.id, parent: record.parent, position: record.position, content: content))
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
        for file in references.links {
            guard try db.one("SELECT kind FROM entries WHERE id=?", [file], { try $0.string(0) }) == "file" else {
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
            INSERT INTO rows(id,document_id,parent_id,position,content) VALUES(?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET parent_id=excluded.parent_id,
                position=excluded.position,content=excluded.content
            WHERE rows.document_id=excluded.document_id
            """, [row.id, document, row.parent, String(row.position), json])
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
        var positions: [String?: Int] = [:]
        var seen = Set<String>()
        var edit = LocalEdit(id: document)
        for row in rows {
            guard UUID(uuidString: row.id) != nil, seen.insert(row.id).inserted,
                  (0...path.count).contains(row.depth) else { throw WorkspaceStoreError.invalidRows }
            path.removeLast(path.count - row.depth)
            let parent = path.last
            let position = positions[parent, default: 0]
            positions[parent] = position + 1
            path.append(row.id)
            var refs = References()
            try refs.collect(row.content)
            let json = String(decoding: try encoder.encode(row.content), as: UTF8.self)
            let old = existing.removeValue(forKey: row.id)
            let contentChanged = old?.json.utf8.elementsEqual(json.utf8) != true
            if let old {
                guard contentChanged || parent != old.parent || position != old.position else { continue }
                try db.run("UPDATE rows SET parent_id=?,position=?,content=? WHERE id=? AND document_id=?",
                           [parent, String(position), json, row.id, document])
            } else {
                try db.run("INSERT INTO rows(id,document_id,parent_id,position,content) VALUES(?,?,?,?,?)",
                           [row.id, document, parent, String(position), json])
            }
            if contentChanged && (old != nil || !refs.assets.isEmpty || !refs.links.isEmpty) {
                try updateReferences(row.id, refs)
            }
            edit.rows.append(SyncRow(id: row.id, parent: parent, position: position, content: row.content))
            if old == nil || old?.parent != parent || old?.position != position { edit.layoutChanged = true }
        }
        for id in existing.keys { try db.run("DELETE FROM rows WHERE id=? AND document_id=?", [id, document]) }
        edit.removed = existing.keys.sorted()
        return edit
    }

    func advance(_ id: String, _ current: Int64) throws -> Int64 {
        let (next, overflow) = current.addingReportingOverflow(1)
        guard !overflow else { throw WorkspaceStoreError.corrupt }
        try db.run("UPDATE entries SET revision=? WHERE id=?", [String(next), id])
        return next
    }

    func save(_ id: String, revision: Int64, rows: [WorkspaceRow]) throws -> Int64 {
        try localWrite { edits in
            guard try self.revision(of: id) == revision else { throw WorkspaceStoreError.conflict }
            let edit = try writeRows(id, rows: rows)
            guard !edit.rows.isEmpty || !edit.removed.isEmpty else { return revision }
            edits.append(edit)
            return try advance(id, revision)
        }
    }

    @discardableResult
    func transfer(row: String, from: String, revision: Int64, to: String,
                  targetRevision: Int64, copy: Bool,
                  validateTarget: ([WorkspaceRow]) throws -> Void = { _ in }) throws -> String {
        guard from != to else { throw WorkspaceStoreError.invalidRows }
        return try localWrite { edits in
            let source = try snapshot(from)
            let target = try snapshot(to)
            guard source.revision == revision, target.revision == targetRevision else {
                throw WorkspaceStoreError.conflict
            }
            var remaining = source.rows
            guard let start = remaining.firstIndex(where: { $0.id == row }) else {
                throw WorkspaceStoreError.invalidRows
            }
            let level = remaining[start].depth
            var end = start + 1
            while end < remaining.count && remaining[end].depth > level { end += 1 }
            let branch = remaining[start..<end].map { item in
                WorkspaceRow(id: copy ? UUID().uuidString : item.id, depth: item.depth - level, content: item.content)
            }
            let combined = target.rows + branch
            try validateTarget(combined)
            if !copy {
                remaining.removeSubrange(start..<end)
                if remaining.isEmpty { remaining.append(Self.blankRow()) }
                edits.append(try writeRows(from, rows: remaining))
                _ = try advance(from, revision)
            }
            edits.append(try writeRows(to, rows: combined))
            _ = try advance(to, targetRevision)
            return branch[0].id
        }
    }
}
