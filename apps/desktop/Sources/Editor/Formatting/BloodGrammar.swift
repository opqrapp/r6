import SwiftHighlight

// Blood 0.0.22, editors/tree-sitter/grammar.js and queries/highlights.scm.
enum BloodGrammar {
    static let grammar = Grammar(
        name: "Blood",
        fileExtensions: ["blood"],
        states: [
            "root": [
                .match(#"^#!.*|//.*"#, .commentLine),
                .match(#"@(?:#\h+|[A-Za-z_]\w*(?:\.\w+)*)"#, .attribute),
                .push(#"r(#*)""#, "raw", delimiter: 1),
                .push("\"\"\"", "block"),
                .push(#"[bc]""#, "literal"),
                .push("\"", "string"),
                .push("'", "character"),
                .match(#"r#[A-Za-z_]\w*"#, .variable),
                .match(#"(fn)\s+((?:r#)?[A-Za-z_]\w*)"#, captures: [1: .keywordDeclaration, 2: .function]),
                .words(["namespace", "struct", "enum", "const", "test", "prop", "trait", "impl",
                        "type", "service", "layer", "bundle", "let", "fn"], .keywordDeclaration),
                .words(["pub", "priv", "mut", "move", "view", "copy", "extern", "shareable",
                        "linear", "dyn", "default"], .modifier),
                .words(["if", "else", "match", "loop", "while", "for", "continue", "return",
                        "break", "try", "assert", "fail", "catch", "defer", "errdefer", "scope",
                        "fork", "all", "race", "race_ok", "with_timeout"], .keywordControl),
                .words(["requires", "ensures", "needs", "fails", "where", "provide", "quote",
                        "is", "as", "in", "from"], .keyword),
                .words(["self", "Self"], .variableBuiltin),
                .words(["true", "false"], .constant),
                .words(["bool", "str", "u8", "u16", "u32", "u64", "i8", "i16", "i32", "i64",
                        "f16", "f32", "f64", "buf", "simd"], .typeBuiltin),
                .match(#"\b\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d[\d_]*)?(?:f32|f64)?\b"#, .number),
                .match(#"\b(?:0[xX][\h_]+|0[bB][01_]+|0[oO][0-7_]+|\d[\d_]*)(?:[iu](?:8|16|32|64))?\b"#, .number),
                .match(#"[A-Z]\w*"#, .type),
                .match(#"[a-z_]\w*(?=\s*\()"#, .functionCall),
                .match(#"(?<=\.)[a-z_]\w*"#, .property),
            ],
            "raw": GrammarState(scope: .string, rules: [.pop("\"\\k")]),
            "block": GrammarState(scope: .string, rules: [.pop("\"\"\"")]),
            "literal": GrammarState(scope: .string, popAtLineEnd: true, rules: [
                .match(#"\\."#, .escape),
                .pop("\""),
            ]),
            "character": GrammarState(scope: .string, popAtLineEnd: true, rules: [
                .match(#"\\."#, .escape),
                .pop("'"),
            ]),
            // Ordinary strings may span lines. Only these allow interpolation.
            "string": GrammarState(scope: .string, rules: [
                .match(#"\\(?:x\h{2}|u\{\+?\h+\}|.)|\$\$"#, .escape),
                .match(#"\$[A-Za-z_][A-Za-z0-9_]*"#, .variable),
                .push(#"\$\{"#, "expression", scope: .interpolation),
                .pop("\""),
            ]),
            "expression": [
                .pop(#"\}"#, scope: .interpolation),
                .push(#"\{"#, "braces"),
                .include("root"),
            ],
            "braces": [
                .push(#"\{"#, "braces"),
                .pop(#"\}"#),
                .include("root"),
            ],
        ]
    )
}
