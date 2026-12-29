import AppKit

struct PaneSplitCommand {
    let command: DesktopCommand
    let direction: PaneDirection

    static let right = PaneSplitCommand(
        command: DesktopCommand(id: "pane.splitRight", title: "오른쪽으로 분할", shortcut: CommandShortcut("d", .command)),
        direction: .right
    )
    static let down = PaneSplitCommand(
        command: DesktopCommand(id: "pane.splitDown", title: "아래로 분할"),
        direction: .down
    )
    static let menuOrder = [right, down]
    static let all = menuOrder + [
        Self(command: DesktopCommand(id: "pane.splitLeft", title: "왼쪽으로 분할"), direction: .left),
        Self(command: DesktopCommand(id: "pane.splitUp", title: "위로 분할"), direction: .up)
    ]
}
