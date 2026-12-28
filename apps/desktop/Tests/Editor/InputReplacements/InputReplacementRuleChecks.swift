import Foundation

func checkInputReplacementRules() throws {
    let disabled = InputReplacements(enabled: false)
    let saved = try JSONEncoder().encode(disabled)
    precondition(InputReplacements.load(saved) == disabled)
    precondition(disabled.match(in: "->", endingAt: 2, typed: ">") == nil)

    var settings = InputReplacements.load(nil)
    precondition(settings.enabled && settings.validationError == nil)
    for (from, to) in [("->", "→"), ("--", "—"), ("=>", "⇒"), ("<-", "←"), ("<=", "⇐")] {
        let result = settings.match(in: from, endingAt: 2, typed: from.last!)
        precondition(result?.0 == NSRange(location: 0, length: 2) && result?.1 == to)
    }

    settings.rules.append(.init(from: "==>", to: "⟹"))
    settings.rules.append(.init(from: "⭐️!", to: "👩‍💻"))
    precondition(settings.match(in: "==>", endingAt: 3, typed: ">")?.1 == "⟹")
    let match = settings.match(in: "앞⭐️!뒤", endingAt: 4, typed: "!")
    precondition(match?.0 == NSRange(location: 1, length: 3) && match?.1 == "👩‍💻")
    precondition(settings.match(in: "->́", endingAt: 2, typed: ">") == nil)

    let canonical = InputReplacements(rules: [
        .init(from: "곡@".decomposedStringWithCanonicalMapping, to: "★"),
        .init(from: "~곡@", to: "☆"),
        .init(from: "o\u{301}!", to: "→")
    ])
    let hangul = "a~곡@b".decomposedStringWithCanonicalMapping
    let longest = canonical.match(in: hangul, endingAt: 6, typed: "@")
    precondition(longest?.0 == NSRange(location: 1, length: 5) && longest?.1 == "☆")
    let accent = canonical.match(in: "앞ó!뒤", endingAt: 3, typed: "!")
    precondition(accent?.0 == NSRange(location: 1, length: 2) && accent?.1 == "→")

    let data = try JSONEncoder().encode(settings)
    precondition(InputReplacements.load(data) == settings)
    precondition(InputReplacements.load(Data("{}".utf8)) == InputReplacements())

    for from in ["가", "👩‍💻", "a b", "a\n", "a\u{fffc}", "a\u{e000}", "->", "-->", String(repeating: "a", count: 17)] {
        var invalid = settings
        invalid.rules.append(.init(from: from, to: "★"))
        precondition(invalid.validationError != nil)
        let data = try JSONEncoder().encode(invalid)
        precondition(InputReplacements.load(data) == InputReplacements())
    }
    for to in ["", "두글자", " ", "\u{200b}", "\u{fffc}", "\u{0301}"] {
        var invalid = settings
        invalid.rules[0].to = to
        precondition(invalid.validationError != nil)
    }
    settings.rules[1].enabled = false
    settings.rules.append(.init(from: "-->", to: "⟶"))
    precondition(settings.validationError == nil && settings.match(in: "--", endingAt: 2, typed: "-") == nil)
    precondition(settings.match(in: "-->", endingAt: 3, typed: ">")?.1 == "⟶")
    print("입력 치환 기본값·규칙 충돌·유니코드·저장 복원 통과")
}
