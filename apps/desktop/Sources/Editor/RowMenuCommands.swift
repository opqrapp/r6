import AppKit

extension EditorCommandModule {
    static let rows = Self(menu: .outline, entries: [
        (.init(id: "outline.newRow", title: "새 행", shortcut: CommandShortcut("\r")),
         #selector(OutlineEditor.newRow(_:))),
        (.init(id: "outline.newChild", title: "새 자식 행", shortcut: CommandShortcut("\r", [.shift, .command])),
         #selector(OutlineEditor.newChild(_:))),
        (.init(id: "outline.groupRows", title: "행 묶기", shortcut: CommandShortcut("g", [.option, .command])),
         #selector(OutlineEditor.groupRows(_:))),
        (.init(id: "outline.duplicateRows", title: "행 복제", shortcut: CommandShortcut("d", [.shift, .command])),
         #selector(OutlineEditor.duplicateRows(_:))),
        (.init(id: "outline.deleteRows", title: "행 삭제", shortcut: CommandShortcut("k", [.shift, .command])),
         #selector(OutlineEditor.deleteRows(_:)))
    ])

    static let indent = Self(menu: .outline, entries: [
        (.init(id: "outline.indentRow", title: "들여쓰기", shortcut: CommandShortcut("\u{f703}", [.control, .command])),
         #selector(OutlineEditor.indentRow(_:))),
        (.init(id: "outline.outdentRow", title: "내어쓰기", shortcut: CommandShortcut("\u{f702}", [.control, .command])),
         #selector(OutlineEditor.outdentRow(_:)))
    ])

    static let move = Self(menu: .outline, entries: [
        (.init(id: "outline.moveRowUp", title: "위로 이동", shortcut: CommandShortcut("\u{f700}", [.control, .command])),
         #selector(OutlineEditor.moveRowUp(_:))),
        (.init(id: "outline.moveRowDown", title: "아래로 이동", shortcut: CommandShortcut("\u{f701}", [.control, .command])),
         #selector(OutlineEditor.moveRowDown(_:)))
    ])
}
