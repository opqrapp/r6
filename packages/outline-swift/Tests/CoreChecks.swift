import Foundation

@MainActor
func checkCore() throws {
    checkOutlineRows()
    try checkOutlineBufferEdits()
    try checkInlineRuns()
    let original = try Outline()
    let mixed = "값가👩🏽‍💻" + String(repeating: "목요일 발송", count: 300)
    try original.setText(mixed, at: 0)
    let parts = "값가👩🏽‍💻\n" + String(repeating: "목요일 발송", count: 300)
    let (split, focus) = try original.editing(.split, 0...0, parts)!
    precondition(split.rows.count == 2 && split.rows[1].id == focus)
    let (merged, _) = try split.editing(.backspace, 1...1)!
    precondition(merged.rows[0].text.utf8.elementsEqual(mixed.utf8))
    do {
        try original.setText("하나\n둘", at: 0)
        preconditionFailure("단일 행에 줄바꿈 허용")
    } catch CocoaError.fileWriteInapplicableStringEncoding {}
    let saved = try original.data()
    let restored = try Outline(data: saved)
    precondition(restored.rows[0].text.utf8.elementsEqual(mixed.utf8))
    precondition(tryInvalidOpen(Data([0xff])))
    precondition(tryInvalidOpen(Data("{}".utf8)))

    let (outline, last) = try original.editing(.paste, 0...0, "결정\n\t발송\n보류")!
    precondition(outline.rows.map(\.depth) == [0, 1, 0] && outline.rows[2].id == last)
    for indent in ["\t", "    "] {
        let (same, caret) = try outline.replacing([(0...1, "결정\n\(indent)발송")], pasting: true)!
        precondition(same === outline && caret == outline.rows[1].id)
    }
    let (flat, _) = try outline.replacing([(0...1, "결정\n발송")], pasting: true)!
    precondition(flat !== outline && flat.rows[1].depth == 0)
    let invalidPaste = try outline.replacing([(0...1, "결정\n\u{0}발송")], pasting: true)
    precondition(invalidPaste == nil)
    let (copy, copied) = try outline.editing(.duplicate, 0...1)!
    precondition(copy.rows[2].id == copied && copy.rows.map(\.depth) == [0, 1, 0, 1, 0])
    let (moved, _) = try copy.editing(.upRows, 2...3, "2")!
    let (remainder, next) = try moved.editing(.deleteRows, 0...1)!
    precondition(next == outline.rows[0].id)
    let encoded = try outline.data()
    let afterDelete = try remainder.data()
    precondition(encoded == afterDelete && original.rows[0].text.utf8.elementsEqual(mixed.utf8))

    let (pasted, childID) = try outline.replacing([(0...0, "회의\n    후속"), (2...2, "끝")], pasting: true)!
    precondition(pasted.rows.map(\.text) == ["회의", "후속", "발송", "끝"])
    precondition(pasted.rows.map(\.depth) == [0, 1, 1, 0] && pasted.rows[1].id == childID)

    let (nested, movedID) = try outline.placingBranch(at: 0, .firstChild, target: 2)!
    precondition(nested.rows.map(\.depth) == [0, 1, 2] && nested.rows[1].id == movedID)
    let (cloned, cloneID) = try nested.placingBranch(at: 1, .before, target: 0, copy: true)!
    precondition(cloned.rows[0].id == cloneID && cloned.rows.map(\.depth) == [0, 1, 0, 1, 2])
    let invalid = try outline.placingBranch(at: 0, .after, target: 1)
    precondition(invalid == nil && outline.rows.map(\.depth) == [0, 1, 0])

    let handle = r6_new()
    var short = [UInt8](repeating: 0, count: 1)
    precondition(r6_edit(handle, 1, 0, 0, [0xff], 1) == 0)
    precondition(r6_set_style(handle, 1, 1) == 0 && r6_set_style(handle, 0, 12) == 0)
    precondition(r6_save(handle, &short, 1) > 1)
    precondition(r6_close(handle))
    precondition(r6_next_id(handle) == 0 && !r6_close(handle))
    try checkRowReuse()
    try checkRowStyles(outline)
    try checkCodeBlockStorage()
}

@MainActor
private func checkRowStyles(_ outline: Outline) throws {
    let draft = try outline.copying()
    for style in RowStyle.allCases {
        try draft.setStyle(style, at: 0)
        let reopened = try Outline(data: draft.data())
        precondition(reopened.rows[0].style == style && reopened.rows[0].text == "결정")
    }
    try draft.setStyle(.heading2, at: 0)
    try draft.setStyle(.checked, at: 1)
    try draft.setText("송부", at: 1)
    precondition(outline.rows.allSatisfy { $0.style == .normal } && outline.rows[1].text == "발송")
    let (copy, _) = try draft.editing(.duplicate, 0...1)!
    precondition(copy.rows.map(\.style) == [.heading2, .checked, .heading2, .checked, .normal])
    let (moved, _) = try draft.placingBranch(at: 0, .after, target: 2)!
    precondition(moved.rows.map(\.style) == [.normal, .heading2, .checked])
    precondition(moved.rows[2].text == "송부" && moved.rows[2].id == draft.rows[1].id)
}

@MainActor
private func tryInvalidOpen(_ data: Data) -> Bool {
    (try? Outline(data: data)) == nil
}

@MainActor
private func checkCodeBlockStorage() throws {
    let outline = try Outline()
    let text = "\r\n\t가가\r👩🏽‍💻\u{2029}\u{0085}\n".codeLines
    precondition(text == "\u{2028}\t가가\u{2028}👩🏽‍💻\u{2028}\u{2028}\u{2028}")
    do {
        try outline.setText(text, at: 0)
        preconditionFailure("일반 행에 코드 줄바꿈 허용")
    } catch CocoaError.fileWriteInapplicableStringEncoding {}
    try outline.setStyle(.code, at: 0)
    try outline.setText(text, at: 0)
    do {
        try outline.setStyle(.normal, at: 0)
        preconditionFailure("여러 줄인 채로 코드 해제")
    } catch CocoaError.coderInvalidValue {}
    let reopened = try Outline(data: outline.data())
    precondition(reopened.rows.count == 1 && reopened.rows[0].style == .code)
    precondition(reopened.rows[0].text.utf8.elementsEqual(text.utf8))
    precondition(reopened.rows[0].storedText.utf8.elementsEqual("\n\t가가\n👩🏽‍💻\n\n\n".utf8))
    let (split, _) = try reopened.editing(.replace, 0...0, reopened.rows[0].storedText)!
    try split.setStyle(.normal, at: 0)
    precondition(split.rows.count == 6 && split.rows.allSatisfy { $0.style == .normal })
}

@MainActor
private func checkCodeLanguage() throws {
    let outline = try Outline()
    do {
        try outline.setLanguage("swift", at: 0)
        preconditionFailure("일반 행에 언어 지정 허용")
    } catch CocoaError.coderInvalidValue {}
    try outline.setStyle(.code, at: 0)
    let plain = try outline.data()
    let longID = String(repeating: "a", count: 32)
    for id in ["", "-bad", "_bad", "Swift", "한", "a\n", longID + "1"] {
        precondition(!id.isCodeLanguageID)
        do {
            try outline.setLanguage(id, at: 0)
            preconditionFailure("잘못된 언어 ID 허용")
        } catch CocoaError.coderInvalidValue {}
    }
    for id in ["swift", "future-grammar_42", longID] {
        try outline.setLanguage(id, at: 0)
        let reopened = try Outline(data: outline.data())
        precondition(reopened.rows[0].language == id)
        let (copy, _) = try reopened.editing(.duplicate, 0...0)!
        precondition(copy.rows.map(\.language) == [id, id])
        try copy.setStyle(.normal, at: 0)
        let result = try Outline(data: copy.data())
        precondition(copy.rows[0].language == nil && result.rows.map(\.language) == [nil, id])
    }
    try outline.setLanguage(nil, at: 0)
    let cleared = try outline.data()
    precondition(cleared == plain)
}

@MainActor
private func checkRowReuse() throws {
    let (base, _) = try Outline().editing(.paste, 0...0, "앞\n가\n뒤")!
    let decomposed = "\u{1100}\u{1161}"
    let (changed, _) = try base.editing(.replace, 1...1, decomposed)!
    precondition(changed.rows[1].text.utf8.elementsEqual(decomposed.utf8))
    let (nested, _) = try changed.editingRows(.indent, [(1...1, "")])!
    precondition(nested.rows.map(\.depth) == [0, 1, 0])
    let (remaining, _) = try nested.editing(.deleteRows, 1...1)!
    precondition(remaining.rows.map(\.id) == [base.rows[0].id, base.rows[2].id])
}
