import AppKit

extension DesktopCommand {
    static let palette = Self(id: "view.commandPalette", title: "명령 팔레트…",
                              shortcut: CommandShortcut("p", [.command, .shift]))
    static let keyboardShortcuts = Self(id: "app.keyboardShortcuts", title: "키보드 단축키 보기…",
                                        shortcut: CommandShortcut("/"))
    static let keybindingsJSON = Self(id: "app.keybindingsJSON", title: "키보드 단축키 열기 (JSON)…")
    static let settings = Self(id: "app.settings", title: "설정…", shortcut: CommandShortcut(","))
    static let inbox = Self(id: "view.toggleInbox", title: "인박스 보기")
    static let focusIn = Self(id: "outline.focusInRow", title: "이 가지에 집중",
                              shortcut: CommandShortcut("\u{f703}", [.option, .command]))
    static let focusOut = Self(id: "outline.focusOut", title: "줌아웃",
                               shortcut: CommandShortcut("\u{f702}", [.option, .command]))
    static let focusParent = Self(id: "outline.focusParent", title: "한 단계 위로")
}
