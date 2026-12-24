import Foundation

@MainActor
func checkCore() throws {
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

    let handle = r6_new()
    var short = [UInt8](repeating: 0, count: 1)
    precondition(r6_edit(handle, 1, 0, 0, [0xff], 1) == 0)
    precondition(r6_save(handle, &short, 1) > 1)
    precondition(r6_close(handle))
    precondition(r6_copy(handle) == 0 && !r6_close(handle))
}

@MainActor
private func tryInvalidOpen(_ data: Data) -> Bool {
    (try? Outline(data: data)) == nil
}
