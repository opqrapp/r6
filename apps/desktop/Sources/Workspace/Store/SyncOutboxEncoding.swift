import Foundation

extension SyncOperation {
    // A paste can insert thousands of rows. Preserve the exact sorted-key wire bytes.
    func outboxPayload() throws -> String {
        guard !seed, changes.count == 1, let change = changes.first,
              change.kind == "document", change.rows.count > 1 else { return try encoded() }

        var header = self
        header.changes = [SyncChange(id: change.id, base: change.base, kind: change.kind, parent: change.parent,
                                     name: change.name, asset: change.asset, rows: [], removed: change.removed)]
        let json = try header.encoded()
        // A string value containing this key would have escaped quotes.
        guard let slot = json.range(of: #""rows":[]"#, options: .literal) else { return try encoded() }
        let end = json.index(before: slot.upperBound)
        var payload = String(json[..<end])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        for (index, row) in change.rows.enumerated() {
            if index > 0 { payload.append(",") }
            if let text = row.unescapedText {
                payload += #"{"content":[{"text":"\#(text)","type":"text"}],"id":"\#(row.id)""#
                if let parent = row.parent { payload += #","parent":"\#(parent)""# }
                payload += #","rank":"\#(row.rank)"}"#
            } else {
                payload += String(decoding: try encoder.encode(row), as: UTF8.self)
            }
        }
        payload += json[end...]
        return payload
    }
}

private extension SyncRow {
    private static func validID(_ id: String) -> Bool {
        // UUID(uuidString:) alone may accept extra bytes after a NUL.
        id.utf8.count == 36 && UUID(uuidString: id) != nil
    }

    var unescapedText: String? {
        guard crdt == nil, content.count == 1, let text = content[0].text,
              content[0] == WorkspacePart(type: .text, text: text),
              RowRank.valid(rank), Self.validID(id), parent.map(Self.validID) ?? true else { return nil }
        let safe = text.utf8.withContiguousStorageIfAvailable { bytes in
            !bytes.contains { $0 < 0x20 || $0 == 0x22 || $0 == 0x5c }
        }
        return safe == true ? text : nil
    }
}
