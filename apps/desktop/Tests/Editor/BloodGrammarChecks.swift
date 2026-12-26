import Foundation
import SwiftHighlight

@MainActor
func checkBloodGrammar() throws {
    let registry = LanguageRegistry(includingBuiltins: false)
    let language = try registry.register(BloodGrammar.grammar)
    precondition(registry.language(named: "blood") == language)
    precondition(registry.language(forPath: "bridge.blood") == language)

    func check(_ source: String, _ expected: [(String, Scope)]) {
        let tokens = language.tokenize(source, registry: registry)
        precondition(tokens.count == expected.count, "Blood tokens: \(tokens)")
        let text = source as NSString
        for (token, (part, scope)) in zip(tokens, expected) {
            let range = NSRange(token.range(in: source), in: source)
            precondition(text.substring(with: range) == part && token.scope == scope, "Blood \(part) \(token)")
        }
    }

    check("""
        @export("r6_get")
        pub fn read() -> u64 { return 0x2Au64 } // 조회
        """, [
            ("@export", .attribute), ("\"r6_get\"", .string),
            ("pub", .modifier), ("fn", .keywordDeclaration), ("read", .function),
            ("u64", .typeBuiltin), ("return", .keywordControl), ("0x2Au64", .number),
            ("// 조회", .commentLine),
        ])
    check("let r#fn = 1.53e-2f32", [
        ("let", .keywordDeclaration), ("r#fn", .variable), ("1.53e-2f32", .number),
    ])
    check(#""안녕 👩🏽‍💻 $name $$ ${say(Row { id: 3 })} 끝""#, [
        ("\"안녕 👩🏽‍💻 ", .string), ("$name", .variable), (" ", .string), ("$$", .escape),
        (" ", .string), ("${", .interpolation), ("say", .functionCall), ("Row", .type),
        ("3", .number), ("}", .interpolation), (" 끝\"", .string),
    ])
    check("r##\"원문 \"# $name\"##\nb\"$x\" c\"$y\" 'A'", [
        ("r##\"원문 \"# $name\"##", .string), ("b\"$x\"", .string),
        ("c\"$y\"", .string), ("'A'", .string),
    ])
    check("\"\"\"첫 줄\n// $name\n끝\"\"\" // 주석", [
        ("\"\"\"첫 줄", .string), ("// $name", .string), ("끝\"\"\"", .string),
        ("// 주석", .commentLine),
    ])
    check("\"입력 중\n$name ${add(1", [
        ("\"입력 중", .string), ("$name", .variable), (" ", .string),
        ("${", .interpolation), ("add", .functionCall), ("1", .number),
    ])
}
