import Foundation

extension Row {
    func settingWebLink(_ href: String?, in range: NSRange) -> [InlineRun] {
        var updated = self
        updated.runs = styling(range) { old in
            var style = old
            style.href = href
            if href != nil { style.marks &= ~InlineStyle.noAutoLink }
            return style
        }
        guard href == nil else { return updated.runs }

        // A manual destination can hide a URL in its label. Suppress only addresses
        // that would otherwise reappear, leaving ordinary words and punctuation alone.
        let links = DetectedWebLink.detect(in: text, excluding: updated.runs)
        let addresses = links.map { NSIntersectionRange($0.range, range) }.filter { $0.length > 0 }
        return updated.styling(addresses) { InlineStyle(marks: $0.marks | InlineStyle.noAutoLink) }
    }
}

/// A single editable link. The range and automatic address refer to the original row text.
struct WebLinkTarget: Equatable {
    let range: NSRange
    let address: String
    let isAutomatic: Bool

    static func resolve(in row: Row, selection: NSRange) -> Self? {
        let text = row.text as NSString
        guard row.style != .code, text.containsInlineRange(selection) else { return nil }
        // Include both edges for a caret, but never guess between adjacent links.
        func containsSelection(_ range: NSRange) -> Bool {
            range.location <= selection.location && NSMaxRange(selection) <= NSMaxRange(range)
        }

        var target: Self?
        var runs = row.runs[...]
        while let first = runs.first, first.range.location <= selection.location {
            runs = runs.dropFirst()
            guard let href = first.style.href else { continue }
            var range = first.range
            while let next = runs.first, next.range.location == NSMaxRange(range), next.style.href == href {
                range = NSUnionRange(range, next.range)
                runs = runs.dropFirst()
            }
            guard containsSelection(range) else { continue }
            guard target == nil else { return nil }
            target = Self(range: range, address: href, isAutomatic: false)
        }
        for link in DetectedWebLink.detect(in: row.text, excluding: row.runs) where containsSelection(link.range) {
            guard target == nil else { return nil }
            target = Self(range: link.range, address: text.substring(with: link.range), isAutomatic: true)
        }
        return target
    }

    func replacingAutomatic(in row: Row, with value: String) throws -> (row: Row, replaced: NSRange) {
        guard isAutomatic, Self.resolve(in: row, selection: range) == self else { throw EditError.changed }
        guard !value.isEmpty, value.utf8.count <= 2048 else { throw EditError.invalid }
        let replaced = changedRange(for: value)
        guard !address.utf8.elementsEqual(value.utf8) else { return (row, replaced) }
        var updated = row
        updated.text = (row.text as NSString).replacingCharacters(in: range, with: value)
        updated.runs = replacingRuns(row.runs, in: replaced, delta: range.length.distance(to: value.utf16.count))
        // A replacement can swallow adjacent punctuation, e.g. an unmatched closing parenthesis.
        let replacement = NSRange(location: range.location, length: value.utf16.count)
        let detected = DetectedWebLink.detect(in: updated.text, excluding: updated.runs)
        guard detected.contains(where: { $0.range == replacement }) else { throw EditError.invalid }
        assert(updated.hasValidRuns)
        return (updated, replaced)
    }

    // Measure only inside the URL so punctuation after it retains its original character ID.
    private func changedRange(for value: String) -> NSRange {
        // NSString's common prefix can end halfway through an emoji's surrogate pair.
        var prefix = 0
        for (a, b) in zip(address.unicodeScalars, value.unicodeScalars) {
            guard a == b else { break }
            prefix = prefix.advanced(by: a.utf16.count)
        }
        let limit = prefix.distance(to: min(range.length, value.utf16.count))
        var suffix = 0
        for (a, b) in zip(address.unicodeScalars.reversed(), value.unicodeScalars.reversed()) {
            guard suffix < limit, a == b else { break }
            suffix = suffix.advanced(by: a.utf16.count)
        }
        assert(suffix <= limit)
        let start = range.location.advanced(by: prefix)
        let end = NSMaxRange(range).advanced(by: -suffix)
        return NSRange(start..<end)
    }

    private func replacingRuns(_ runs: [InlineRun], in changed: NSRange, delta: Int) -> [InlineRun] {
        guard !runs.isEmpty else { return [] }
        let start = changed.location
        let end = NSMaxRange(changed)
        var result: [InlineRun] = []
        for run in runs where run.range.location < start {
            result.appendRun(from: run.range.location, to: min(start, NSMaxRange(run.range)), run.style)
        }
        let marks = inheritedMarks(in: runs, from: start, to: end)
        result.appendRun(from: start, to: end.advanced(by: delta), InlineStyle(marks: marks))
        for run in runs where NSMaxRange(run.range) > end {
            let left = max(end, run.range.location).advanced(by: delta)
            result.appendRun(from: left, to: NSMaxRange(run.range).advanced(by: delta), run.style)
        }
        return result
    }

    // Only styles shared by the entire changed text survive. Insertions use a neighbor inside the URL.
    private func inheritedMarks(in runs: [InlineRun], from start: Int, to end: Int) -> Int {
        var cursor = start == NSMaxRange(range) ? start.advanced(by: -1) : start
        var marks = InlineStyle.mask
        for run in runs where NSMaxRange(run.range) > cursor {
            guard run.range.location <= cursor else { return 0 }
            marks &= run.style.marks
            cursor = NSMaxRange(run.range)
            if cursor >= end { return marks }
        }
        return 0
    }

    private enum EditError: LocalizedError {
        case changed, invalid

        var errorDescription: String? {
            switch self {
            case .changed: "원래 링크를 다시 확인하세요."
            case .invalid: "http://, https:// 또는 www. 주소를 입력하세요."
            }
        }
    }
}
