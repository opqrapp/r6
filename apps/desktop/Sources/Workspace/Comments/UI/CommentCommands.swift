import AppKit

enum CommentCommands {
    static let add = DesktopCommand(id: "comment.add", title: "댓글 추가",
                                    shortcut: CommandShortcut("m", [.shift, .command]))
}
