enum CompletedRowsCommands {
    static let toggle = DesktopCommand(id: "view.toggleCompletedRows", title: "완료된 항목 숨기기")
    static let showTitle = "완료된 항목 보기"

    static func title(hiding: Bool) -> String {
        hiding ? showTitle : toggle.title
    }
}
