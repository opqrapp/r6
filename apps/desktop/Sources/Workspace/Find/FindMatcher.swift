import Foundation

enum FindMatcher {
    static func searchTerm(_ query: String, options: FindOptions) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return options.regex ? query : trimmed
    }

    static func search(_ items: [FindItem], query: String, options: FindOptions, limit: Int,
                       preferred: FindDocumentID? = nil, documentOrder: Bool = false,
                       firstPerDocument: Bool = false) -> FindResults {
        guard let term = searchTerm(query, options: options) else {
            return FindResults(hits: [], more: false)
        }
        let count = max(0, limit)
        if options.regex {
            return pattern(items, query: term, options: options, limit: count, deadline: .now + .seconds(1),
                           preferred: preferred, firstPerDocument: firstPerDocument)
        }

        let literal = Literal(term, options: options)
        var page = MatchPage(limit: count)
        func append(_ candidate: Candidate) {
            guard var match = candidate.first else {
                page.append(FindHit(item: candidate.item, occurrence: 0, ranges: candidate.highlights))
                return
            }
            var occurrence = 0
            var previousEnd = 0
            repeat {
                let range = candidate.field.highlight(match)
                if range.location >= previousEnd {
                    page.append(FindHit(item: candidate.item, occurrence: occurrence, ranges: [range]))
                    if firstPerDocument || !page.needs(candidate.item) { break }
                    previousEnd = range.upperBound
                    occurrence += 1
                }
                guard let next = literal.first(in: candidate.field, from: match.upperBound) else { break }
                match = next
            } while !Task.isCancelled
        }
        if documentOrder || firstPerDocument {
            for indices in documents(items, preferred: preferred) ?? [] {
                for index in indices {
                    if Task.isCancelled { return FindResults(hits: [], more: false) }
                    guard page.needs(items[index]) else { return page.result }
                    if let candidate = literal.candidate(items[index]) {
                        append(candidate)
                        if firstPerDocument { break }
                    }
                }
            }
        } else {
            for (_, candidate) in ranked(items, literal: literal, limit: count, preferred: preferred) {
                if Task.isCancelled { return FindResults(hits: [], more: false) }
                guard page.needs(candidate.item) else { break }
                append(candidate)
            }
        }
        return page.result
    }

    private typealias Score = (tier: Int, gap: Int, starts: Int, adjacent: Int, offset: Int, length: Int)
    private struct DocumentRank {
        let isPreferred: Bool
        let score: Score

        func precedes(_ other: DocumentRank) -> Bool {
            if isPreferred != other.isPreferred { return isPreferred }
            return score < other.score
        }
    }

    // Rank whole documents by their best match, including rows beyond the requested page.
    private static func ranked(_ items: [FindItem], literal: Literal, limit: Int,
                               preferred: FindDocumentID?) -> [(DocumentRank, Candidate)] {
        // Each item contributes at least one hit. One extra also covers a comment
        // that precedes the first match in its containing text segment.
        let capacity = limit < items.count ? items.index(after: limit) : items.count
        var best: [(DocumentRank, Candidate)] = []
        var rows: [Candidate] = []
        for indices in documents(items, preferred: preferred) ?? [] {
            rows.removeAll(keepingCapacity: true)
            var score: Score?
            for index in indices {
                if Task.isCancelled { return [] }
                guard let candidate = literal.candidate(items[index]) else { continue }
                if rows.count < capacity { rows.append(candidate) }
                if score.map({ candidate.score < $0 }) ?? true { score = candidate.score }
                if rows.count == capacity, candidate.item.id.document == preferred { break }
            }
            guard let score, let first = rows.first else { continue }
            let rank = DocumentRank(isPreferred: first.item.id.document == preferred, score: score)
            if best.count == capacity, let last = best.last, !rank.precedes(last.0) { continue }
            var lower = 0
            var upper = best.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if rank.precedes(best[middle].0) { upper = middle }
                else { lower = best.index(after: middle) }
            }
            best.insert(contentsOf: rows.lazy.map { (rank, $0) }, at: lower)
            if best.count > capacity { best.removeSubrange(capacity...) }
            if rank.isPreferred && best.count == capacity { break }
        }
        return best
    }

    private struct Candidate {
        let item: FindItem
        let field: FindField
        let first: NSRange?
        let highlights: [NSRange]
        let score: Score
    }

    private struct Literal {
        let term: String
        let letters: [String]
        let initialQuery: Bool
        let foldCase: Bool
        let wholeWord: Bool

        init(_ query: String, options: FindOptions) {
            let normalized = query.precomposedStringWithCanonicalMapping
            term = options.matchCase ? normalized : normalized.lowercased()
            letters = options.wholeWord ? [] : term.unicodeScalars.map(String.init)
            initialQuery = !options.wholeWord && term.utf16.allSatisfy(FindField.initials.contains)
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
            let field = FindField(item.text, matchCase: !foldCase, matchInitials: initialQuery)
            let match = first(in: field, from: 0)
            let title = field.title
            if let match, match.upperBound <= title.length {
                let tier = match == title ? 0 : match.location == 0 ? 1 : 2
                let start = field.startsWord(at: match.location) ? -1 : 0
                return Candidate(item: item, field: field, first: match, highlights: [],
                                 score: (tier, 0, start, 0, match.location, title.length))
            }
            if letters.count > 1, let fuzzy = subsequence(in: field) {
                return Candidate(item: item, field: field, first: match, highlights: fuzzy.ranges,
                                 score: (3, fuzzy.gap, -fuzzy.starts, -fuzzy.adjacent, fuzzy.offset, title.length))
            }
            guard let match else { return nil }
            let tier = match.length == field.key.length ? 4 : match.location == 0 ? 5 : 6
            let start = field.startsWord(at: match.location) ? -1 : 0
            return Candidate(item: item, field: field, first: match, highlights: [],
                             score: (tier, 0, start, 0, match.location, title.length))
        }

        private func subsequence(in field: FindField)
            -> (ranges: [NSRange], gap: Int, starts: Int, adjacent: Int, offset: Int)? {
            let key = field.key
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
