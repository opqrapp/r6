import AppKit
import SwiftHighlight

@MainActor
func checkCodeSyntax() async throws {
    let examples = [
        "bash": "echo \"hello\"", "blood": "pub fn greet() {}", "c": "int i = 0;",
        "cpp": "class Cat {};", "csharp": "public class X {}", "css": "p { color: red; }",
        "diff": "-before\n+after\n", "docker": "FROM alpine", "go": "package main",
        "graphql": "query { viewer { id } }", "html": "<b>안녕</b>", "java": "public class Test {}",
        "javascript": "const answer = 42", "json": "{\"key\": true}", "jsx": "<App value={1} />",
        "kotlin": "val name = 1", "lua": "local x = 1", "markdown": "# 제목", "objectivec": "@interface Test",
        "python": "def greet():\n  pass", "ruby": "def greet\nend", "rust": "fn main() {}",
        "sql": "SELECT * FROM tasks", "swift": "let x = 1", "toml": "name = \"r6\"", "typescript": "type T = number",
        "tsx": "const a = <p>사과</p>", "xml": "<root />", "yaml": "enabled: true"
    ]
    precondition(CodeSyntax.languages.map(\.id) == examples.keys.sorted())
    precondition(CodeSyntax.language("unknown") == nil && CodeSyntax.language("js") == nil)
    for (id, source) in examples {
        guard let language = CodeSyntax.language(id) else { preconditionFailure("문법 누락 \(id)") }
        let session = HighlightSession(language: language, text: source)
        let tokens = CodeSyntax.tokens(session.tokens, in: source)
        precondition(!tokens.isEmpty, "강조 실패 \(id)")
        var end = 0
        for token in tokens {
            precondition(token.range.location >= end && token.range.length > 0)
            end = NSMaxRange(token.range)
            precondition(end <= source.utf16.count && Range(token.range, in: source) != nil)
        }
    }

    checkCodeColors()
    checkCodeRanges()
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return CodeSyntax.tokens([Token(range: 0..<3, scope: .keyword)], in: "let")
    }
    let ignored = await cancelled.value
    precondition(ignored.isEmpty)
    print("SwiftHighlight 29개 언어, 다크·라이트 색상, UTF-16 범위와 취소 통과")
}

@MainActor
private func checkCodeColors() {
    guard let swift = CodeSyntax.language("swift") else { preconditionFailure() }
    let line = "let text = \"한글🍏\" + String(42) // 결과"
    let session = HighlightSession(language: swift, text: "// 첫 줄\n" + line)
    let tokens = CodeSyntax.tokens(session.lineRelativeTokens(inLine: 1), in: line)
    func color(_ part: String) -> NSColor? {
        let range = (line as NSString).range(of: part)
        return tokens.first(where: { $0.range == range })?.color
    }
    guard let keyword = color("let"), let string = color("\"한글🍏\""),
          let comment = color("// 결과"), let number = color("42") else {
        preconditionFailure("한글과 이모지가 포함된 코드의 UTF-16 범위 오류")
    }
    let colors = [keyword, string, comment, number]
    func resolve(_ name: NSAppearance.Name) -> [NSColor] {
        guard let appearance = NSAppearance(named: name) else { preconditionFailure() }
        var resolved: [NSColor] = []
        appearance.performAsCurrentDrawingAppearance {
            resolved = colors.compactMap { $0.usingColorSpace(.sRGB) }
        }
        return resolved
    }
    let light = resolve(.aqua)
    let dark = resolve(.darkAqua)
    precondition(Set(light).count == colors.count && Set(dark).count == colors.count)
    precondition(zip(light, dark).allSatisfy { $0.brightnessComponent < $1.brightnessComponent })
}

private func checkCodeRanges() {
    let source = "🍏a한b"
    let tokens = [
        Token(range: 4..<5, scope: .string),
        Token(range: 5..<8, scope: "string.quoted.double"),
        Token(range: 8..<9, scope: "unknown")
    ]
    let ranges = CodeSyntax.tokens(tokens, in: source).map(\.range)
    precondition(ranges == [NSRange(location: 2, length: 2)])
    let first = Token(range: 0..<4, scope: .string)
    for range in [(-1)..<0, 0..<0, 0..<1, 2..<4, 4..<10] {
        precondition(CodeSyntax.tokens([Token(range: range, scope: .string)], in: source).isEmpty)
    }
    precondition(CodeSyntax.tokens([first, first], in: source).isEmpty)
    precondition(CodeSyntax.tokens([tokens[0], first], in: source).isEmpty)
}
