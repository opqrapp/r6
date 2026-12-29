import AppKit

enum PaneTabCommands {
    static let newTab = DesktopCommand(id: "pane.newTab", title: "새 탭…", shortcut: CommandShortcut("t", .command))
    static let reopenTab = DesktopCommand(id: "pane.reopenTab", title: "닫은 탭 다시 열기",
                                          shortcut: CommandShortcut("t", [.command, .shift]))
    static let previousTab = DesktopCommand(id: "pane.previousTab", title: "이전 탭",
                                            shortcut: CommandShortcut("\t", [.control, .shift]))
    static let nextTab = DesktopCommand(id: "pane.nextTab", title: "다음 탭", shortcut: CommandShortcut("\t", .control))
    static let all = [newTab, reopenTab, previousTab, nextTab]
}
