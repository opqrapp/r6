import Foundation

extension FindMatcher {
    static func pattern(_ items: [FindItem], query: String, options: FindOptions, limit: Int,
                        deadline: ContinuousClock.Instant) -> FindResults {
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
            return FindResults(hits: [], more: false, error: "정규식이 올바르지 않습니다.")
        }

        let timeout = FindResults(hits: [], more: false, error: "정규식 검색 시간이 초과되었습니다. 패턴을 더 구체적으로 입력하세요.")
        var hits: [FindHit] = []
        var empty = false
        for item in items {
            if Task.isCancelled { return FindResults(hits: [], more: false) }
            if ContinuousClock.now >= deadline { return timeout }
            let source = item.text as NSString
            var occurrence = 0
            var more = false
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
                guard hits.count < limit else { more = true; stop.pointee = true; return }
                let highlight = source.rangeOfComposedCharacterSequences(for: range)
                hits.append(FindHit(item: item, occurrence: occurrence, ranges: [highlight]))
                occurrence += 1
            }
            if Task.isCancelled { return FindResults(hits: [], more: false) }
            if failed { return timeout }
            if more { return FindResults(hits: hits, more: true) }
        }
        let error = hits.isEmpty && empty ? "일치한 위치에 표시할 텍스트가 없습니다." : nil
        return FindResults(hits: hits, more: false, error: error)
    }
}
