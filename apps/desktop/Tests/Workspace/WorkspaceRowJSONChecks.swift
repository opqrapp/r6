import Foundation

@MainActor
func checkWorkspaceRowJSON() throws {
    let decoder = JSONDecoder()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

    func check(_ parts: [WorkspacePart], previous: String?, plain: Bool = false) throws {
        let expected = try encoder.encode(parts)
        let stored = try WorkspaceStore.encodeContent(parts, previous: previous, using: encoder)
        precondition(stored.utf8.elementsEqual(expected))
        let decoded = try WorkspaceStore.decodeContent(stored, using: decoder)
        precondition(decoded == parts)
        let encoded = try encoder.encode(decoded)
        precondition(encoded == expected)
        precondition((WorkspaceStore.plainText(in: stored) != nil) == plain)
    }

    let previous = #"[{"text":"가","type":"text"}]"#
    for text in ["", "가", "가", "e\u{301} 👩🏽‍💻 / 📝", String(repeating: "긴 본문", count: 500)] {
        try check([.init(type: .text, text: text)], previous: previous, plain: true)
    }
    try check([.init(type: .text, text: "\"\\\t")], previous: previous)
    try check([.init(type: .text, text: "가", name: "설명")], previous: previous)
    try check([.init(type: .text, text: "가"), .init(type: .text, text: "나")], previous: previous)
    try check([.init(type: .style, style: .code), .init(type: .text, text: "가\n나")], previous: previous)
    let alternate = #"[{"type":"text", "text":"\uAC00"}]"#
    let decoded = try WorkspaceStore.decodeContent(alternate, using: decoder)
    precondition(decoded.first?.text == "가")
    try check(decoded, previous: alternate, plain: true)

    // An overlapping pair of delimiters is not an empty string.
    for invalid in [#"[{"text":","type":"text"}]"#, #"[{"text":"a"b","type":"text"}]"#,
                    #"[{"text":"\q","type":"text"}]"#, previous.replacingOccurrences(of: "가", with: "\n")] {
        precondition(WorkspaceStore.plainText(in: invalid) == nil)
        do {
            _ = try WorkspaceStore.decodeContent(invalid, using: decoder)
            preconditionFailure("잘못된 본문 JSON 허용")
        } catch is DecodingError {}
    }
}
