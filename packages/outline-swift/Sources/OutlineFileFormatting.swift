import Foundation

/// The v3 file keeps the same preorder and sparse, row-ID-keyed inline runs.
/// Blood remains responsible for validating the tree, styles and text. Documents
/// without inline formatting still use its original version 1 or 2 bytes.
@MainActor
enum OutlineFileFormatting {
    static func encode(_ rows: OutlineRows, nextID: UInt64) throws -> Data {
        let data = try OutlineBuffer(rows, nextID: nextID).data(count: rows.count)
        var formatting: [String: [InlineRun]] = [:]
        for row in rows where !row.runs.isEmpty { formatting[String(row.id)] = row.runs }
        guard !formatting.isEmpty else { return data }
        guard var document = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileWriteUnknown)
        }
        document["version"] = 3
        document["formatting"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(formatting))
        return try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys])
    }

    static func decode(_ data: Data?) throws -> (rows: OutlineRows, nextID: UInt64) {
        do {
            let buffer = try OutlineBuffer(data: data)
            return (try OutlineRows(buffer.rows()), try buffer.nextID())
        } catch CocoaError.fileReadCorruptFile {
            guard let data, let decoded = try? decodeFormatted(data) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return decoded
        }
    }

    private static func decodeFormatted(_ data: Data) throws -> (rows: OutlineRows, nextID: UInt64) {
        guard var document = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              document["version"] as? Int == 3, let source = document["rows"] as? [[String: Any]],
              let first = source.first, let metadata = document.removeValue(forKey: "formatting") as? [String: Any],
              !metadata.isEmpty, metadata.count <= source.count else { throw CocoaError(.fileReadCorruptFile) }
        document["version"] = first["style"] == nil ? 1 : 2
        let buffer = try OutlineBuffer(data: JSONSerialization.data(withJSONObject: document))
        var rows = try buffer.rows()
        var formatting = try JSONDecoder().decode([String: [InlineRun]].self,
                                                 from: JSONSerialization.data(withJSONObject: metadata))
        for index in rows.indices {
            guard let runs = formatting.removeValue(forKey: String(rows[index].id)) else { continue }
            rows[index].runs = runs
            guard !runs.isEmpty, rows[index].hasValidRuns else { throw CocoaError(.fileReadCorruptFile) }
        }
        guard formatting.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return (OutlineRows(rows), try buffer.nextID())
    }
}
