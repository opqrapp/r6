#if R6_BLOOD_TESTS
import Foundation

// Compare the incremental C ABI path against a fresh original-editor analysis.
// No windows, appearance changes or drawing context are needed.
func checkSyntaxBridge() {
    let original = "let a = 1\nlet b = \"한글👩🏽‍💻\"\n*/\nlet c = 3\n"
    let opened = "/*\nlet b = \"한글👩🏽‍💻\"\n*/\nlet c = 3\n"
    let translated = "let a = 1\n\nlet b = \"한글👩🏽‍💻\"\n*/\nlet c = 3\n"
    for language in CodeSyntax.languages {
        for source in [original, opened, translated, original] {
            let block = source.replacingOccurrences(of: "\n", with: "\u{2028}")
            guard let fresh = CodeAnalysis.analyzeBlock(block, language: language.id, previous: nil)
            else { preconditionFailure("분석 누락 · \(language.id)") }
            let words = syntaxWords(Array(source.utf8), language: language.id, capacity: source.utf16.count * 3)
            var offset = 0
            var at = 0
            for line in fresh.lines {
                for token in line.tokens {
                    precondition(at + 3 <= words.count)
                    precondition(words[at] == offset + token.range.location)
                    precondition(words[at + 1] == token.range.length)
                    let pair = words[at + 2]
                    precondition(pair >> 48 == 1)
                    precondition(pair & 0xffffff == token.rgb.light)
                    precondition((pair >> 24) & 0xffffff == token.rgb.dark)
                    at += 3
                }
                offset += line.text.utf16.count + 1
            }
            precondition(at == words.count)
        }
    }
    precondition(syntaxWords([0xff], language: "swift", capacity: 3).isEmpty)
    precondition(syntaxWords(Array(original.utf8), language: "swift", capacity: 3).isEmpty)
    precondition(syntaxWords(Array(original.utf8), language: "future", capacity: 100).isEmpty)
}

private func syntaxWords(_ input: [UInt8], language: String, capacity: Int) -> [UInt64] {
    var words = Array(repeating: UInt64.max, count: capacity + 1)
    let name = Array(language.utf8)
    let count = desktopSyntax(input, input.count, name, name.count, &words, capacity)
    precondition(words[capacity] == UInt64.max && count <= capacity / 3)
    return Array(words.prefix(Int(count) * 3))
}
#endif
