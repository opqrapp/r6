import Foundation

extension CommandWhen {
    struct Parser {
        private let source: String
        private var rest: Substring

        init(_ text: String) {
            source = text
            rest = text[...]
        }

        mutating func parse() throws -> Condition {
            guard source.utf8.count <= 1024 else {
                throw Failure(errorDescription: "조건식은 1,024바이트까지 입력할 수 있습니다.")
            }
            skipSpaces()
            if rest.isEmpty { return .constant(true) }
            let condition = try disjunction(depth: 0)
            guard rest.isEmpty else { throw error("&& 또는 || 연산자가 필요합니다.") }
            return condition
        }

        private mutating func disjunction(depth: Int) throws -> Condition {
            var terms = [try conjunction(depth: depth)]
            while take("||") { terms.append(try conjunction(depth: depth)) }
            return terms.count == 1 ? terms[0] : .any(terms)
        }

        private mutating func conjunction(depth: Int) throws -> Condition {
            var terms = [try term(depth: depth)]
            while take("&&") { terms.append(try term(depth: depth)) }
            return terms.count == 1 ? terms[0] : .all(terms)
        }

        private mutating func term(depth: Int) throws -> Condition {
            let negate = take("!")
            if take("(") {
                guard depth < 16 else { throw error("괄호는 16단계까지만 중첩할 수 있습니다.") }
                let condition = try disjunction(depth: depth + 1)
                guard take(")") else { throw error("닫는 괄호가 필요합니다.") }
                return negate ? .not(condition) : condition
            }
            let key = word()
            guard !key.isEmpty else { throw error("조건 키나 괄호가 필요합니다.") }
            if key == "true" || key == "false" { return .constant((key == "true") != negate) }
            guard CommandWhen.keys.contains(key) else { throw error("알 수 없는 조건 키 ‘\(key)’입니다.") }
            if negate { return .not(.flag(key)) }
            if take("=~") { return .pattern(key, try pattern()) }
            if take("===") || take("==") { return try equality(key) }
            if take("!==") || take("!=") { return .not(try equality(key)) }
            for op in Comparison.allCases where take(op.rawValue) {
                guard let number = Double(word()), number.isFinite else {
                    throw error("비교할 숫자가 필요합니다.")
                }
                return .number(key, op, number)
            }
            return .flag(key)
        }

        private mutating func equality(_ key: String) throws -> Condition {
            if rest.first == "'" {
                let value = try delimited(by: "'")
                skipSpaces()
                return .equals(key, value)
            }
            switch word() {
            case "": throw error("비교할 값이 필요합니다.")
            // Unquoted booleans test the key's truth value. Quoted text compares literally.
            case "true": return .flag(key)
            case "false": return .not(.flag(key))
            case let value: return .equals(key, value)
            }
        }

        private mutating func skipSpaces() {
            rest = rest.drop(while: \.isWhitespace)
        }

        private mutating func take(_ token: String) -> Bool {
            guard rest.hasPrefix(token) else { return false }
            rest = rest.dropFirst(token.count)
            skipSpaces()
            return true
        }

        private mutating func word() -> String {
            let value = rest.prefix { $0.isLetter || $0.isNumber || "._:+#-".contains($0) }
            rest = rest[value.endIndex...]
            skipSpaces()
            return String(value)
        }

        private mutating func delimited(by quote: Character) throws -> String {
            precondition(rest.first == quote)
            rest.removeFirst()
            var result = ""
            while let character = rest.popFirst() {
                if character == quote { return result }
                if character == "\\" {
                    guard let escaped = rest.popFirst() else { break }
                    if quote == "/" || (escaped != quote && escaped != "\\") { result.append("\\") }
                    result.append(escaped)
                } else {
                    result.append(character)
                }
            }
            throw error(quote == "/" ? "정규식을 /로 닫아 주세요." : "문자열을 작은따옴표로 닫아 주세요.")
        }

        private mutating func pattern() throws -> NSRegularExpression {
            guard rest.first == "/" else { throw error("정규식을 /로 감싸 주세요.") }
            let text = try delimited(by: "/")
            let insensitive = take("i")
            skipSpaces()
            guard !text.isEmpty, text.utf8.count <= 128 else {
                throw error("정규식은 1~128바이트로 입력해 주세요.")
            }
            // Permit a single group and a single repeated atom. Never repeat a group or use backreferences.
            enum SetPosition { case opening, negated, body }
            var sets = [SetPosition]()
            var group = false
            var repetition = false
            var escaped = false
            var previous: Character?
            for scalar in text.unicodeScalars {
                let character = Character(scalar)
                let token = escaped ? nil : character
                defer { previous = token }
                if escaped {
                    guard #"\/.^$|?*+()[]{}-dswDSWbtnr"#.contains(character) else {
                        throw error("정규식에 지원하지 않는 이스케이프가 있습니다.")
                    }
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                    continue
                }
                // A nested set counts as a member of its parent. ICU treats ] as a
                // literal immediately after [ or [^.
                if let position = sets.popLast() {
                    if token == "^" && position == .opening {
                        sets.append(.negated)
                    } else if token != "]" || position != .body {
                        sets.append(.body)
                    }
                }
                if token == "[" { sets.append(.opening) }
                guard sets.isEmpty, let token else { continue }
                if token == "(" {
                    guard !group else { throw error("정규식 그룹은 하나만 사용할 수 있습니다.") }
                    group = true
                } else if "*+?".contains(token) {
                    guard !repetition, previous != "(", previous != ")" else {
                        throw error("정규식 반복은 단일 문자나 문자 집합에 한 번만 사용할 수 있습니다.")
                    }
                    repetition = true
                } else if token == "{" || token == "}" {
                    throw error("정규식에서 중괄호 반복을 사용할 수 없습니다.")
                }
            }
            guard sets.isEmpty,
                  let regex = try? NSRegularExpression(pattern: text, options: insensitive ? [.caseInsensitive] : []) else {
                throw error("정규식이 올바르지 않습니다.")
            }
            return regex
        }

        private struct Failure: LocalizedError {
            let errorDescription: String?
        }

        private func error(_ message: String) -> Failure {
            let position = source.distance(from: source.startIndex, to: rest.startIndex) + 1
            return Failure(errorDescription: "조건식 \(position)번째 문자에서 \(message)")
        }
    }
}
