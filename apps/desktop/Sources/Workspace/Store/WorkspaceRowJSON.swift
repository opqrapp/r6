import Foundation

extension WorkspaceStore {
    struct StoredRow {
        let id: String
        let parent: String?
        let rank: String
        let json: String

        init(_ row: WorkspaceSQL.Record) throws {
            id = try row.string(0)
            rank = try row.string(2)
            guard UUID(uuidString: id) != nil, RowRank.valid(rank) else {
                throw WorkspaceStoreError.corrupt
            }
            parent = try row.optional(1)
            json = try row.string(3)
        }
    }

    // Recognize only our sorted-key encoding of one unescaped text part.
    // Every other spelling, escape and metadata field goes through JSONDecoder.
    nonisolated static func plainText(in json: String) -> String? {
        let prefix = #"[{"text":""#.utf8
        let suffix = #"","type":"text"}]"#.utf8
        return json.utf8.withContiguousStorageIfAvailable { bytes -> String? in
            guard bytes.starts(with: prefix) else { return nil }
            let tail = bytes.dropFirst(prefix.count)
            guard tail.count >= suffix.count, tail.suffix(suffix.count).elementsEqual(suffix) else { return nil }
            let text = tail.dropLast(suffix.count)
            guard !text.contains(where: { $0 < 0x20 || $0 == 0x22 || $0 == 0x5c }) else { return nil }
            return String(decoding: text, as: UTF8.self)
        } ?? nil
    }

    static func decodeContent(_ json: String, using decoder: JSONDecoder) throws -> [WorkspacePart] {
        if let text = plainText(in: json) { return [.init(type: .text, text: text)] }
        return try decoder.decode([WorkspacePart].self, from: Data(json.utf8))
    }

    static func encodeContent(_ parts: [WorkspacePart], previous: String?, using encoder: JSONEncoder) throws -> String {
        if let previous, parts.count == 1, let text = parts[0].text,
           parts[0] == WorkspacePart(type: .text, text: text),
           let stored = plainText(in: previous), sameUTF8(stored, text) {
            return previous
        }
        return String(decoding: try encoder.encode(parts), as: UTF8.self)
    }
}
