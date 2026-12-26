import Foundation

/// Sibling ranks use the same byte order in Swift, SQLite BINARY and Go.
/// A trailing zero would make two spellings of the same fraction possible.
enum RowRank {
    private static let digits = Array("0123456789abcdef".utf8)
    private static let limit = 512

    static func valid(_ key: String) -> Bool {
        let bytes = key.utf8
        return (1...limit).contains(bytes.count) && bytes.last != 48 &&
            bytes.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    // Old event logs are immutable. Match the database migration exactly.
    static func legacy(_ position: Int64) -> String {
        precondition(position >= 0)
        return String(format: "8%016llx8", position)
    }

    // A new document has a single creator. Its initial rows need no collision suffix.
    static func initial(_ index: Int) throws -> String {
        guard let offset = UInt32(exactly: index) else { throw WorkspaceStoreError.invalidRows }
        return "8" + hex(offset) + "8"
    }

    /// An entire paste shares a UUID, so concurrent pastes in one gap stay together.
    /// nil requests a new set of ranks for this parent when the precision budget runs out.
    static func keys(between left: String?, and right: String?, count: Int) -> [String]? {
        guard count >= 0, UInt32(exactly: count) != nil,
              left.map(valid) ?? true, right.map(valid) ?? true else { return nil }
        if let left, let right, left >= right { return nil }
        if count == 0 { return [] }
        guard let prefix = gap(left, right) else { return nil }
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let base = prefix + nonce
        guard base.utf8.count <= limit - (count == 1 ? 1 : 9) else { return nil }
        if count == 1 { return [base + "8"] }
        return (0..<count).map { base + hex(UInt32($0)) + "8" }
    }

    private static func hex(_ value: UInt32) -> String {
        var bytes = [UInt8](repeating: 48, count: 8)
        var rest = value
        for i in bytes.indices.reversed() {
            bytes[i] = digits[Int(rest & 15)]
            rest >>= 4
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func gap(_ left: String?, _ right: String?) -> String? {
        // Leave room for repeated prepends and appends without extending the key.
        if left == nil && right == nil { return "80000000" }
        if left == nil || right == nil, let edge = left ?? right {
            let head = String(edge.prefix(8))
            guard let value = UInt32(head, radix: 16) else { return nil }
            let start = value << (4 * (8 - head.utf8.count))
            if left == nil, start > 0 { return hex(start - 1) }
            if right == nil, start < UInt32.max { return hex(start + 1) }
        }
        let low = Array((left ?? "").utf8)
        let high = Array((right ?? "").utf8)
        var bounded = right != nil
        var result: [UInt8] = []
        for i in 0..<limit {
            let lower = i < low.count ? value(low[i]) : 0
            if bounded && i >= high.count { return nil }
            let upper = bounded ? value(high[i]) : digits.count
            if upper - lower > 1 {
                result.append(digits[(lower + upper) / 2])
                return String(decoding: result, as: UTF8.self)
            }
            result.append(digits[lower])
            if lower < upper { bounded = false }
        }
        return nil
    }

    private static func value(_ byte: UInt8) -> Int {
        assert((48...57).contains(byte) || (97...102).contains(byte))
        return Int(byte) - (byte < 97 ? 48 : 87)
    }
}
