import AppKit
import SwiftHighlight

struct CodeToken: Sendable {
    let range: NSRange
    fileprivate let ink: Int

    @MainActor var color: NSColor { Self.colors[ink] }

    var rgb: (light: Int, dark: Int) {
        let entry = Self.palette[ink]
        return (entry.light, entry.dark)
    }

    private static let palette: [(scopes: [Scope], light: Int, dark: Int)] = [
        ([.comment, .commentLine, .commentBlock, .commentDocumentation, .quote, .strikethrough], 0x586675, 0x9CAAB8),
        ([.keyword, .keywordControl, .keywordDeclaration, .modifier, .attribute, .preprocessor,
          .bold, .heading, .listMarker], 0x9A246B, 0xFF8AC6),
        ([.string, .stringQuoted, .stringRegex, .stringSpecial, .character, .inlineCode, .link], 0xA43725, 0xFFA385),
        ([.number, .constant, .constantOther, .escape], 0x3645AC, 0xB2B9FF),
        ([.function, .functionCall, .functionBuiltin, .italic], 0x6542A2, 0xD4ACFF),
        ([.type, .typeBuiltin, .namespace, .tag], 0x006D6A, 0x72D8CE),
        ([.variable, .variableBuiltin, .parameter, .property, .label, .tagAttribute, .key,
          .changed, .diffHeader, .diffRange], 0x005DAC, 0x83C5FF),
        ([.operator, .punctuation, .interpolation], 0x46566C, 0xBDC7D6),
        ([.inserted], 0x15713A, 0x83DCA0),
        ([.deleted, .invalid], 0xAF252F, 0xFF949E)
    ]

    private static let inks = Dictionary(uniqueKeysWithValues: palette.enumerated().flatMap { index, style in
        style.scopes.map { ($0, index) }
    })

    fileprivate static func ink(for scope: Scope) -> Int? {
        var current: Scope? = scope
        while let candidate = current {
            if let ink = inks[candidate] { return ink }
            current = candidate.parent
        }
        return nil
    }

    @MainActor private static let colors = palette.map { style in
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let rgb = dark ? style.dark : style.light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
    }
}

enum CodeSyntax {
    static let languages: [(id: String, title: String)] = [
        ("bash", "Bash"), ("blood", "Blood"), ("c", "C"), ("cpp", "C++"), ("csharp", "C#"),
        ("css", "CSS"), ("diff", "Diff"), ("docker", "Dockerfile"), ("go", "Go"), ("graphql", "GraphQL"),
        ("html", "HTML"), ("java", "Java"), ("javascript", "JavaScript"), ("json", "JSON"),
        ("jsx", "JSX"), ("kotlin", "Kotlin"), ("lua", "Lua"), ("markdown", "Markdown"),
        ("objectivec", "Objective-C"), ("python", "Python"), ("ruby", "Ruby"), ("rust", "Rust"),
        ("sql", "SQL"), ("swift", "Swift"), ("toml", "TOML"), ("tsx", "TSX"),
        ("typescript", "TypeScript"), ("xml", "XML"), ("yaml", "YAML")
    ]

    private static let registry: LanguageRegistry = {
        let registry = LanguageRegistry.shared
        do {
            try registry.register(BloodGrammar.grammar)
        } catch {
            assertionFailure("Blood grammar registration failed: \(error)")
        }
        return registry
    }()

    static func language(_ id: String) -> Language? {
        guard languages.contains(where: { $0.id == id }) else { return nil }
        return registry.language(named: id)
    }

    static func tokens(_ tokens: [Token], in source: String) -> [CodeToken] {
        guard !tokens.isEmpty, !Task.isCancelled else { return [] }
        let length = source.utf8.count
        let ascii = length == source.utf16.count
        var scalars = source.unicodeScalars.makeIterator()
        var bytes = 0
        var units = 0

        // Input ranges are ordered byte offsets. Walk each scalar at most once, including gaps.
        func utf16Offset(_ target: Int) -> Int? {
            if ascii { return target }
            while bytes < target, let scalar = scalars.next() {
                bytes += scalar.utf8.count
                units += scalar.utf16.count
            }
            return bytes == target ? units : nil
        }

        var result: [CodeToken] = []
        result.reserveCapacity(tokens.count)
        var previousEnd = 0
        for token in tokens {
            let range = token.range
            guard range.lowerBound >= previousEnd, !range.isEmpty, range.upperBound <= length,
                  let start = utf16Offset(range.lowerBound), let end = utf16Offset(range.upperBound)
            else { return [] }
            previousEnd = range.upperBound
            guard let ink = CodeToken.ink(for: token.scope) else { continue }
            if let last = result.last, last.ink == ink, NSMaxRange(last.range) == start {
                let merged = NSRange(location: last.range.location, length: end - last.range.location)
                result[result.count - 1] = CodeToken(range: merged, ink: ink)
            } else {
                result.append(CodeToken(range: NSRange(location: start, length: end - start), ink: ink))
            }
        }
        return Task.isCancelled ? [] : result
    }
}
