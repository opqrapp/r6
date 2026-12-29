import AppKit

@MainActor
func checkPaneCommandMenus(_ owner: WorkspaceWindow) {
    let main = NSMenu()
    main.installPaneCommands()
    let expected = PaneTabCommands.all + PaneSplitCommand.menuOrder.map(\.command)
    let keys = main.commandItems.compactMap { $0.identifier?.rawValue }
    precondition(keys.count == Set(keys).count && keys.allSatisfy { $0.hasPrefix("pane.") })
    precondition(keys.filter(Set(expected.map(\.id)).contains) == expected.map(\.id))
    let shortcuts: [(String, String, NSEvent.ModifierFlags)] = [
        ("새 탭…", "t", .command), ("닫은 탭 다시 열기", "t", [.command, .shift]),
        ("이전 탭", "\t", [.control, .shift]), ("다음 탭", "\t", .control), ("오른쪽으로 분할", "d", .command)
    ]
    let bound = main.items.filter { !$0.keyEquivalent.isEmpty }
    precondition(bound.count == shortcuts.count)
    for (item, expected) in zip(bound, shortcuts) {
        precondition(item.title == expected.0 && item.keyEquivalent == expected.1)
        precondition(item.keyEquivalentModifierMask == expected.2 && item.target == nil)
    }
    let splits = ["오른쪽으로 분할", "아래로 분할"]
    let mainSplits = main.items.filter { $0.title.hasSuffix("분할") }
    precondition(mainSplits.map(\.title) == splits + ["왼쪽으로 분할", "위로 분할"])

    let host = owner.paneView
    let group = owner.paneLayout.activeGroup!
    let more = host.moreMenu()
    precondition(more.item(withTitle: "즐겨찾기에 추가")?.target === owner)
    precondition(more.item(withTitle: "파일 첨부…")?.action == #selector(owner.attachFile(_:)))
    precondition(main.items.allSatisfy { !$0.title.contains("띄우기") && !$0.title.contains("최소화") })
    for menu in [more, host.moveMenu(group.id), host.tabMenu(for: group)] {
        precondition(menu.items.allSatisfy { !$0.title.contains("띄우기") && !$0.title.contains("최소화") })
        let items = menu.items.filter { $0.title.hasSuffix("분할") }
        precondition(items.map(\.title) == splits)
        precondition(items.compactMap { $0.identifier?.rawValue } == ["pane.splitRight", "pane.splitDown"])
        precondition(items[0].keyEquivalent == (menu === more ? "d" : "") && items[1].keyEquivalent.isEmpty)
        if menu === more { precondition(items[0].keyEquivalentModifierMask == .command) }
        for (item, direction) in zip(items, [PaneDirection.right, .down]) {
            guard case let .split(id, actual) = item.representedObject as? PaneAction else {
                preconditionFailure("‘\(item.title)’에 분할 동작이 없습니다.")
            }
            precondition(item.target === host && id == group.id && actual == direction)
        }
    }
}
