import Foundation

extension ShortcutRulesJSON {
    /// The decoder already accepted an array of flat objects with string values. Scan only
    /// quotes, comments and object ends so a slash or brace in a when expression is inert.
    static func comments(in source: String, replacing old: [ShortcutRule], with rules: [ShortcutRule]) -> [Int: [String]] {
        guard source.contains("//") || source.contains("/*") else { return [:] }
        let scalars = Array(source.unicodeScalars)
        var comments = [Int: [String]]()
        var index = 0
        var entry = 0
        var trailingEntry: Int?
        var quote: Unicode.Scalar?
        var positions = [Int: Int]()
        for (i, rule) in old.enumerated() {
            if let j = rules.firstIndex(of: rule) { positions[i] = j }
        }
        let retained = Set(positions.values)
        for (i, rule) in old.enumerated() where positions[i] == nil {
            // An inline edit changes one rule in place. Deleted rules leave their notes at the end.
            positions[i] = rules.indices.first {
                !retained.contains($0) && rules[$0].id == rule.id && rules[$0].removal == rule.removal
            }
        }
        while index < scalars.count {
            let scalar = scalars[index]
            index += 1
            if let delimiter = quote {
                if scalar == "\\" { index += 1 }
                else if scalar == delimiter { quote = nil }
            } else if scalar == "\"" || scalar == "'" {
                quote = scalar
            } else if scalar == "}" {
                trailingEntry = entry
                entry += 1
            } else if scalar == "{" || scalar == "]" || CharacterSet.newlines.contains(scalar) {
                trailingEntry = nil
            } else if scalar == "/", index < scalars.count {
                let start = index - 1
                if scalars[index] == "/" {
                    // JSONDecoder treats Unicode line separators inside // comments as content.
                    while index < scalars.count, scalars[index] != "\r", scalars[index] != "\n" { index += 1 }
                } else if scalars[index] == "*" {
                    index += 1
                    while index + 1 < scalars.count, scalars[index] != "*" || scalars[index + 1] != "/" { index += 1 }
                    index = min(scalars.count, index + 2)
                } else { continue }
                let note = String(String.UnicodeScalarView(scalars[start..<index]))
                // Keep end-of-line notes with the preceding rule, even after its comma.
                let next = scalars[index...].first { !CharacterSet.whitespaces.contains($0) }
                let owner = next == "{" ? entry : trailingEntry ?? entry
                comments[positions[owner] ?? rules.count, default: []].append(note)
                if note.contains(where: \.isNewline) { trailingEntry = nil }
            }
        }
        return comments
    }
}
