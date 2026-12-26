import Foundation

/// A row's live set is ordered by immutable fractional keys. A run needs one
/// prefix, even when a paste inserts many thousands of Unicode scalars.
struct CRDTSpan: Codable, Equatable, Sendable {
    static let maxRuns = 1 << 18
    static let maxPrefix = 512 - 9

    let prefix: String
    let start: Int
    var count: Int

    static func validate(_ spans: [Self], content: [WorkspacePart]) throws {
        guard spans.count <= maxRuns else { throw SyncFailure.size }
        var remaining = CRDTBody.count(content)
        var previous = ""
        for span in spans {
            guard (1...maxPrefix).contains(span.prefix.utf8.count), RowRank.valid(span.prefix + "8"),
                  UInt32(exactly: span.start) != nil, span.count > 0, span.count <= remaining,
                  span.count - 1 <= Int(UInt32.max) - span.start, previous < span.first else {
                throw SyncFailure.invalid
            }
            remaining -= span.count
            previous = span.last
        }
        guard remaining == 0 else { throw SyncFailure.invalid }
    }

    static func inserting(_ count: Int, after prior: Self?, before right: String?,
                          continuing own: inout Self?) throws -> Self {
        guard count > 0, UInt32(exactly: count) != nil else { throw SyncFailure.size }
        let left = prior?.last
        // Only this writer can extend the range it allocated. Remember both
        // ends even after a deletion; no deleted ID may be handed out again.
        if let range = own {
            let end = range.start + range.count
            if range.last == left, end <= Int(UInt32.max) - (count - 1) {
                let next = Self(prefix: range.prefix, start: end, count: count)
                if next.last < (right ?? "g") {
                    own = Self(prefix: range.prefix, start: range.start, count: range.count + count)
                    return next
                }
            }
            if range.first == right, range.start >= count {
                let next = Self(prefix: range.prefix, start: range.start - count, count: count)
                if (left ?? "") < next.first {
                    own = Self(prefix: range.prefix, start: next.start, count: range.count + count)
                    return next
                }
            }
        }
        let prefix = try allocatePrefix(after: left, before: right)
        let start = (Int(UInt32.max) - count) / 2
        let span = Self(prefix: prefix, start: start, count: count)
        assert((left ?? "") < span.first && span.last < (right ?? "g"))
        own = span
        return span
    }

    // Two writers alternating in one gap cannot extend each other's run.
    // Step through adjacent fractions at the longer edge before bisecting
    // again. Each fresh run still has a distinct UUID and its own index range.
    private static func allocatePrefix(after left: String?, before right: String?) throws -> String {
        let edges = [(left ?? "", 1), (right ?? "", -1)]
        for (key, step) in edges.sorted(by: { $0.0.utf8.count > $1.0.utf8.count }) {
            let fraction = key.dropLast(32 + 9) // UUID, scalar index and terminator.
            guard fraction.utf8.count >= 8, let edge = Int(fraction.suffix(8), radix: 16),
                  let next = UInt32(exactly: edge + step) else { continue }
            let prefix = String(fraction.dropLast(8)) + RowRank.hex(next)
            guard (left ?? "") < prefix, prefix + "g" < (right ?? "g") else { continue }
            return prefix + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        }
        guard let key = RowRank.keys(between: left, and: right, count: 1)?.first,
              key.utf8.count <= maxPrefix + 1 else { throw SyncFailure.size }
        let prefix = key.dropLast()
        guard prefix.utf8.count <= maxPrefix - 8 else { return String(prefix) }
        // Center a new fractional range immediately before the writer UUID.
        return String(prefix.dropLast(32)) + "80000000" + String(prefix.suffix(32))
    }

    var first: String { key(0) }
    var last: String { key(count - 1) }

    func key(_ index: Int) -> String {
        assert((0..<count).contains(index))
        return prefix + RowRank.hex(UInt32(start + index)) + "8"
    }

    // A later run can land between any two members of this run.
    func before(_ key: String) -> Int {
        if key <= first { return 0 }
        if key > last { return count }
        var low = 0
        var high = count
        while low < high {
            let mid = low + (high - low) / 2
            if self.key(mid) < key { low = mid + 1 }
            else { high = mid }
        }
        return low
    }
}

extension SyncRow {
    // Legacy rows, seeds and newly inserted rows share the same deterministic
    // initial IDs. Each subsequent edit sends the IDs of the visible sequence.
    var spans: [CRDTSpan] {
        if let crdt { return crdt }
        let count = CRDTBody.count(content)
        return count == 0 ? [] : [CRDTSpan(prefix: "8", start: 0, count: count)]
    }
}

/// A forward-only cursor. No ID array proportional to the number of characters.
struct SpanCursor {
    private var spans: ArraySlice<CRDTSpan>

    init(_ row: SyncRow) { spans = row.spans[...] }

    var first: CRDTSpan? { spans.first }

    mutating func pop(_ count: Int) -> CRDTSpan {
        let span = spans[spans.startIndex]
        precondition(count > 0 && count <= span.count)
        if count == span.count {
            spans.removeFirst()
        } else {
            spans[spans.startIndex] = CRDTSpan(prefix: span.prefix, start: span.start + count, count: span.count - count)
        }
        return CRDTSpan(prefix: span.prefix, start: span.start, count: count)
    }

    mutating func take(_ count: Int, into result: inout [CRDTSpan]) throws {
        var remaining = count
        while remaining > 0 {
            guard let first else { throw SyncFailure.invalid }
            let span = pop(min(first.count, remaining))
            result.appendRun(span)
            remaining -= span.count
        }
    }

    mutating func skip(_ count: Int) throws {
        var remaining = count
        while remaining > 0 {
            guard let first else { throw SyncFailure.invalid }
            remaining -= pop(min(first.count, remaining)).count
        }
    }
}

extension Array where Element == CRDTSpan {
    mutating func appendRun(_ span: CRDTSpan) {
        if let last, last.prefix == span.prefix, last.start + last.count == span.start {
            self[count - 1].count += span.count
        } else {
            assert(last.map { $0.last < span.first } ?? true)
            append(span)
        }
    }
}
