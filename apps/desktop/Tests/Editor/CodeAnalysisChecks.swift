import AppKit

@MainActor
func checkCodeAnalysis() async throws {
    func compare(_ text: String, _ old: CodeAnalysis?, _ expected: Range<Int>, language: String = "swift") async -> CodeAnalysis {
        let source = text.codeLines
        guard let result = await CodeAnalysis.analyze(source, language: language, previous: old),
              let full = await CodeAnalysis.analyze(source, language: language, previous: nil) else {
            preconditionFailure("코드 분석 결과 누락")
        }
        precondition(result.changed == expected, "다시 분석한 줄 \(result.changed), 예상 \(expected)")
        precondition(result.lines.count == full.lines.count)
        for (a, b) in zip(result.lines, full.lines) {
            precondition(a.text.utf8.elementsEqual(b.text.utf8) && a.end == b.end)
            precondition(a.tokens.map(\.range) == b.tokens.map(\.range))
            precondition(a.tokens.map(\.color) == b.tokens.map(\.color))
        }
        return result
    }

    let initial = "let a = 1\nlet b = 2\n*/\nlet c = 3\n"
    let first = await compare(initial, nil, 0..<5)
    let edited = await compare("let a = 1\nlet b = \"한글 👩🏽‍💻\"\n*/\nlet c = 3\n", first, 1..<2)
    precondition(edited.changedRange == NSRange(location: 10, length: "let b = \"한글 👩🏽‍💻\"".utf16.count))
    let comment = await compare("/*\nlet b = 2\n*/\nlet c = 3\n", edited, 0..<3)
    let closed = await compare(initial, comment, 0..<3)
    let longer = await compare("let a = 1\n\nlet b = 2\n*/\nlet c = 3\n", closed, 1..<2)
    _ = await compare(initial, longer, 1..<1)

    let blood = await compare("let a = 1\nlet b = 2\nlet c = 3", nil, 0..<3, language: "blood")
    _ = await compare("let a = \"입력 중\nlet b = 2\nlet c = 3", blood, 0..<3, language: "blood")

    let line = "let name = \"안녕 🌏\" // greeting\n"
    let longText = String(repeating: line, count: 1_500)
    precondition(longText.utf16.count > 32_768)
    let long = await compare(longText, nil, 0..<1_501)
    let half = String(repeating: line, count: 750)
    _ = await compare(half + "let i = 0\n" + half, long, 750..<751)
    let overLimit = String(repeating: "a", count: CodeAnalysis.maxLength + 1)
    let skipped = await CodeAnalysis.analyze(overLimit, language: "swift", previous: long)
    precondition(skipped == nil)
    let dense = String(repeating: "1 ", count: CodeAnalysis.maxTokens + 1)
    let overBudget = await CodeAnalysis.analyze(dense, language: "swift", previous: nil)
    precondition(overBudget == nil)
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return await CodeAnalysis.analyze(initial.codeLines, language: "swift", previous: first)
    }
    let ignored = await cancelled.value
    precondition(ignored == nil)
    print("SwiftHighlight 증분 분석, 주석·문자열 전파, 긴 블록과 취소 검사 통과")
}
