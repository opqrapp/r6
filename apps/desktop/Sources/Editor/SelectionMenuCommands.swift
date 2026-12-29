import AppKit

extension EditorCommandModule {
    static let selection = Self(menu: .selection, entries: [
        (.init(id: "selection.selectWord", title: "단어 선택", shortcut: CommandShortcut("w", .control)),
         #selector(NSTextView.selectWord(_:))),
        (.init(id: "selection.selectSentence", title: "문장 선택", shortcut: CommandShortcut("s", .control)),
         #selector(OutlineEditor.selectSentence(_:))),
        (.init(id: "selection.selectParagraph", title: "문단 선택", shortcut: CommandShortcut("l", [.shift, .command])),
         #selector(NSTextView.selectParagraph(_:))),
        (.init(id: "selection.selectBranch", title: "가지 선택", shortcut: CommandShortcut("b", [.shift, .command])),
         #selector(OutlineEditor.selectBranch(_:)))
    ])

    static let selectionSize = Self(menu: .selection, entries: [
        (.init(id: "selection.expandSelection", title: "선택 확장", shortcut: CommandShortcut("\u{f700}", [.option, .command])),
         #selector(OutlineEditor.expandSelection(_:))),
        (.init(id: "selection.contractSelection", title: "선택 축소", shortcut: CommandShortcut("\u{f701}", [.option, .command])),
         #selector(OutlineEditor.contractSelection(_:)))
    ])

    static let mode = Self(menu: .outline, entries: [
        (.init(id: "outline.toggleOutlineMode", title: "텍스트 · 개요 모드 전환"),
         #selector(OutlineEditor.toggleOutlineMode(_:)))
    ])
}
