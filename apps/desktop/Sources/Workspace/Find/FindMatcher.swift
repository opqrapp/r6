import Foundation

enum FindMatcher {
    static func searchTerm(_ query: String, options: FindOptions) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return options.regex ? query : trimmed
    }

    static func search(_ items: [FindItem], query: String, options: FindOptions, limit: Int) -> FindResults {
        guard let term = searchTerm(query, options: options) else {
            return FindResults(hits: [], more: false)
        }
        let count = max(0, limit)
        if options.regex {
            return pattern(items, query: term, options: options, limit: count, deadline: .now + .seconds(1))
        }

        let literal = Literal(term, options: options)
        // Each candidate yields at least one hit. One extra candidate is enough to tell if more exist.
        let capacity = count < items.count ? count + 1 : items.count
        var best: [Candidate] = []
        for item in items {
            if Task.isCancelled { return FindResults(hits: [], more: false) }
            guard let candidate = literal.candidate(item) else { continue }
            if best.count == capacity, let last = best.last {
                guard candidate.score < last.score else { continue }
                best.removeLast()
            }
            var lower = 0
            var upper = best.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if candidate.score < best[middle].score { upper = middle }
                else { lower = best.index(after: middle) }
            }
            best.insert(candidate, at: lower)
        }

        var hits: [FindHit] = []
        for candidate in best {
            if Task.isCancelled { return FindResults(hits: [], more: false) }
            guard var match = candidate.first else {
                if hits.count == count { return FindResults(hits: hits, more: true) }
                hits.append(FindHit(item: candidate.item, occurrence: 0, ranges: candidate.highlights))
                continue
            }
            var occurrence = 0
            var previousEnd = 0
            repeat {
                let range = candidate.field.highlight(match)
                if range.location >= previousEnd {
                    if hits.count == count { return FindResults(hits: hits, more: true) }
                    hits.append(FindHit(item: candidate.item, occurrence: occurrence, ranges: [range]))
                    previousEnd = range.upperBound
                    occurrence += 1
                }
                guard let next = literal.first(in: candidate.field, from: match.upperBound) else { break }
                match = next
            } while !Task.isCancelled
        }
        return FindResults(hits: hits, more: false)
    }

    // The first line plays the role of a card title. Rank it ahead of body-only matches.
    private struct Candidate {
        let item: FindItem
        let field: FindField
        let first: NSRange?
        let highlights: [NSRange]
        let score: (tier: Int, gap: Int, starts: Int, adjacent: Int, offset: Int, length: Int)
    }

    private struct Literal {
        static let initials = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ".utf16)
        let term: String
        let letters: [String]
        let initialQuery: Bool
        let foldCase: Bool
        let wholeWord: Bool

        init(_ query: String, options: FindOptions) {
            let normalized = query.precomposedStringWithCanonicalMapping
            term = options.matchCase ? normalized : normalized.lowercased()
            letters = options.wholeWord ? [] : term.unicodeScalars.map(String.init)
            initialQuery = !options.wholeWord && term.utf16.allSatisfy(Self.initials.contains)
            // Case conversion cannot create or remove a Hangul syllable or initial.
            foldCase = !options.matchCase && !initialQuery && !term.utf16.allSatisfy { (0xAC00...0xD7A3).contains($0) }
            wholeWord = options.wholeWord
        }

        func first(in field: FindField, from start: Int) -> NSRange? {
            var offset = start
            let key = field.key
            while offset < key.length {
                let range = key.range(of: term, options: .literal, range: NSRange(offset..<key.length))
                guard range.location != NSNotFound else { return nil }
                if !wholeWord || field.isWord(range) { return range }
                if Task.isCancelled { return nil }
                // A rejected match may overlap the next whole word, e.g. xfoo-foo-foo.
                offset = range.lowerBound + 1
            }
            return nil
        }

        func candidate(_ item: FindItem) -> Candidate? {
            let field = FindField(item.text, matchCase: !foldCase)
            let match = first(in: field, from: 0)
            let title = field.title
            let key = initialQuery ? initials(in: field.key.substring(with: title)) : field.key
            let exact = initialQuery ? key.range(of: term, options: .literal) : match
            if let exact, exact.location != NSNotFound, exact.upperBound <= title.length {
                let tier = exact == title ? 0 : exact.location == 0 ? 1 : 2
                let start = field.startsWord(at: exact.location) ? -1 : 0
                return Candidate(item: item, field: field, first: match,
                                 highlights: match == nil ? [field.highlight(exact)] : [],
                                 score: (tier, 0, start, 0, exact.location, title.length))
            }
            if letters.count > 1, let fuzzy = subsequence(in: key, field: field) {
                return Candidate(item: item, field: field, first: match, highlights: fuzzy.ranges,
                                 score: (3, fuzzy.gap, -fuzzy.starts, -fuzzy.adjacent, fuzzy.offset, title.length))
            }
            guard let match else { return nil }
            let tier = match.length == field.key.length ? 4 : match.location == 0 ? 5 : 6
            let start = field.startsWord(at: match.location) ? -1 : 0
            return Candidate(item: item, field: field, first: match, highlights: [],
                             score: (tier, 0, start, 0, match.location, title.length))
        }

        private func initials(in title: String) -> NSString {
            let units = title.utf16.map { unit in
                guard (0xAC00...0xD7A3).contains(unit) else { return unit }
                return Self.initials[Int((unit - 0xAC00) / 588)]
            }
            return String(decoding: units, as: UTF16.self) as NSString
        }

        private func subsequence(in key: NSString, field: FindField)
            -> (ranges: [NSRange], gap: Int, starts: Int, adjacent: Int, offset: Int)? {
            let length = field.title.length
            guard term.utf16.count <= length else { return nil }
            var ranges: [NSRange] = []
            var offset = 0
            var starts = 0
            var adjacent = 0
            var end = 0
            for letter in letters {
                guard end < length, !Task.isCancelled else { return nil }
                let range = key.range(of: letter, options: .literal, range: NSRange(end..<length))
                guard range.location != NSNotFound else { return nil }
                if ranges.isEmpty { offset = range.location }
                else if range.location == end { adjacent += 1 }
                if field.startsWord(at: range.location) { starts += 1 }
                let highlight = field.highlight(range)
                if let last = ranges.last, last.upperBound >= highlight.location {
                    ranges[ranges.index(before: ranges.endIndex)] = NSUnionRange(last, highlight)
                } else {
                    ranges.append(highlight)
                }
                end = range.upperBound
            }
            return (ranges, end - offset - term.utf16.count, starts, adjacent, offset)
        }
    }
}
