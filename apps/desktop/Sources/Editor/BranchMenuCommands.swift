import AppKit

extension EditorCommandModule {
    static let fold = Self(menu: .outline, entries: [
        (.init(id: "outline.collapseRow", title: "접기", shortcut: CommandShortcut("9")),
         #selector(OutlineEditor.collapseRow(_:))),
        (.init(id: "outline.expandRow", title: "펼치기", shortcut: CommandShortcut("0")),
         #selector(OutlineEditor.expandRow(_:))),
        (.init(id: "outline.collapseCompletely", title: "하위 행까지 접기", shortcut: CommandShortcut("9", [.option, .command])),
         #selector(OutlineEditor.collapseCompletely(_:))),
        (.init(id: "outline.expandCompletely", title: "하위 행까지 펼치기", shortcut: CommandShortcut("0", [.option, .command])),
         #selector(OutlineEditor.expandCompletely(_:)))
    ])

    static let focus = Self(menu: .outline, entries: [
        (.focusIn, #selector(OutlineEditor.focusInRow(_:))),
        (.focusOut, #selector(OutlineEditor.focusOutRow(_:))),
        (.focusParent, #selector(OutlineEditor.focusParentRow(_:))),
        (.init(id: "outline.goHome", title: "전체 개요 보기"),
         #selector(OutlineEditor.goHome(_:)))
    ])
}
