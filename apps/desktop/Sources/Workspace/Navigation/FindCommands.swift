import AppKit

enum FindCommands {
    static let open = DesktopCommand(id: "search.open", title: "찾기…", shortcut: CommandShortcut("k"))
    static let current = DesktopCommand(id: "search.currentDocument", title: "현재 문서에서 찾기…",
                                        shortcut: CommandShortcut("f"))
}
