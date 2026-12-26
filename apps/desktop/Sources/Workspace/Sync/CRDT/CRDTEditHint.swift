import Foundation

/// A row-local TextKit replacement. The unchanged prefix and suffix are
/// measured in UTF-16 units, even when an attachment occupies one unit.
struct CRDTEditHint: Sendable, Equatable {
    private let before: Int
    private let after: Int
    private let prefix: Int
    private let suffix: Int

    var range: NSRange { NSRange(location: prefix, length: before - prefix - suffix) }

    // The group may have grown since its first key registered an undo action.
    static func inverse(of range: NSRange?, live: [WorkspacePart], restoring original: [WorkspacePart]) -> Self? {
        guard let range else { return nil }
        let before = CRDTBody.column(at: Int.max, in: live)
        let after = CRDTBody.column(at: Int.max, in: original)
        let size = before - after + range.length
        guard size >= 0 else { return nil }
        return Self(replacing: NSRange(location: range.location, length: size), before: before, after: after)
    }

    init?(replacing range: NSRange, before: Int, after: Int) {
        let start = range.location
        guard start != NSNotFound, start >= 0, start <= before, start <= after,
              range.length >= 0, range.length <= before - start else { return nil }
        let end = before - start - range.length
        guard end <= after - start else { return nil }
        self.before = before
        self.after = after
        prefix = start
        suffix = end
    }

    // Adjacent typing, backspacing and IME replacements stay one edit. Keep
    // disjoint changes on the ordinary diff path to preserve the intervening IDs.
    func followed(by next: Self) -> Self? {
        guard after == next.before, prefix <= after - next.suffix,
              next.prefix <= after - suffix else { return nil }
        let start = min(prefix, next.prefix)
        let removed = before - start - min(suffix, next.suffix)
        return Self(replacing: NSRange(location: start, length: removed), before: before, after: next.after)
    }

    // Only repetitive text can let a greedy prefix consume the actual suffix.
    // Validate both edges again, including the byte spelling of Unicode text.
    func matchingSuffix(from old: [WorkspacePart], to new: [WorkspacePart], retained: Int) -> Int? {
        guard before != after, suffix > retained else { return nil }
        if old.count == 1, new.count == 1, let a = old[0].text, let b = new[0].text,
           old[0] == WorkspacePart(type: .text, text: a), new[0] == WorkspacePart(type: .text, text: b) {
            guard let left = edges(in: a, length: before), let right = edges(in: b, length: after),
                  a.utf8[..<left.start].elementsEqual(b.utf8[..<right.start]),
                  a.utf8[left.end...].elementsEqual(b.utf8[right.end...]) else { return nil }
            return a.unicodeScalars[left.end...].count
        }
        guard CRDTBody.column(at: Int.max, in: old) == before,
              CRDTBody.column(at: Int.max, in: new) == after else { return nil }

        func matching(_ units: Int, backwards: Bool) -> Int? {
            var lhs = CRDTBody(old)
            var rhs = CRDTBody(new)
            var remaining = units
            var count = 0
            while remaining > 0 {
                guard let atom = lhs.next(backwards: backwards), atom.utf16Count <= remaining,
                      atom == rhs.next(backwards: backwards) else { return nil }
                remaining -= atom.utf16Count
                count += 1
            }
            return count
        }
        guard matching(prefix, backwards: false) != nil else { return nil }
        return matching(suffix, backwards: true)
    }

    private func edges(in text: String, length: Int) -> (start: String.Index, end: String.Index)? {
        let units = text.utf16
        guard units.count == length else { return nil }
        let start = units.index(units.startIndex, offsetBy: prefix)
        let end = units.index(units.endIndex, offsetBy: -suffix)
        guard start.samePosition(in: text.unicodeScalars) != nil,
              end.samePosition(in: text.unicodeScalars) != nil else { return nil }
        return (start, end)
    }
}
