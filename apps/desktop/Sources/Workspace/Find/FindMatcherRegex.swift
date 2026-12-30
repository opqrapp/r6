import Foundation

extension FindMatcher {
    static let invalidPattern = "정규식을 확인해 주세요"

    static func pattern(_ items: [FindItem], query: String, options: FindOptions, limit: Int,
                        deadline: ContinuousClock.Instant, preferred: FindDocumentID? = nil,
                        firstPerDocument: Bool = false) -> FindResults {
        let expression: NSRegularExpression
        do {
            var flags: NSRegularExpression.Options = [.anchorsMatchLines]
            if !options.matchCase { flags.insert(.caseInsensitive) }
            // Validate the pattern itself before wrapping any alternation in a noncapturing group.
            let original = try NSRegularExpression(pattern: query, options: flags)
            if options.wholeWord {
                let word = #"[\p{L}\p{N}\p{M}\p{Pc}]"#
                expression = try NSRegularExpression(pattern: "(?<!\(word))(?:\(query))(?!\(word))", options: flags)
            } else {
                expression = original
            }
        } catch {
            return FindResults(hits: [], more: false, error: invalidPattern)
        }

        let timeout = FindResults(hits: [], more: false, error: "정규식 검색 시간이 초과되었습니다. 패턴을 더 구체적으로 입력하세요.")
        var page = MatchPage(limit: limit)
        var empty = false
        func appendMatches(in item: FindItem) -> FindResults? {
            let source = item.text as NSString
            var occurrence = 0
            var failed = false
            // Check during ICU backtracking as well as between rows.
            expression.enumerateMatches(in: item.text, options: [.reportProgress, .reportCompletion],
                                        range: NSRange(0..<source.length)) { result, flags, stop in
                if flags.contains(.internalError) || ContinuousClock.now >= deadline || Task.isCancelled {
                    failed = true
                    stop.pointee = true
                    return
                }
                guard let range = result?.range else { return }
                guard range.length > 0 else { empty = true; return }
                let highlight = source.rangeOfComposedCharacterSequences(for: range)
                page.append(FindHit(item: item, occurrence: occurrence, ranges: [highlight]))
                if firstPerDocument || !page.needs(item) { stop.pointee = true }
                occurrence += 1
            }
            if Task.isCancelled { return FindResults(hits: [], more: false) }
            if failed { return timeout }
            return nil
        }
        guard let groups = documents(items, preferred: preferred, deadline: deadline) else { return timeout }
        for indices in groups {
            for index in indices {
                if Task.isCancelled { return FindResults(hits: [], more: false) }
                if ContinuousClock.now >= deadline { return timeout }
                guard page.needs(items[index]) else { return page.result }
                if let result = appendMatches(in: items[index]) { return result }
                if firstPerDocument && page.result.hits.last?.item.id.document == items[index].id.document { break }
            }
        }
        var result = page.result
        if result.hits.isEmpty && !result.more && empty { result.error = "일치한 위치에 표시할 텍스트가 없습니다." }
        return result
    }
}
