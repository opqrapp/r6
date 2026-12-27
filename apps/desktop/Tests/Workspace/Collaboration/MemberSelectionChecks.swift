import AppKit

extension CommentComposer {
    var mentionChoices: [NSButton] {
        subviews.compactMap { $0 as? NSButton }.filter { $0.imagePosition == .imageLeading }
    }
}

@MainActor
func checkMemberSelection(_ composer: CommentComposer) {
    let me = UUID().uuidString
    let a = CommentMember(userID: "123456AB-6A12-48AB-B5CD-25CFCC1258FA", email: "min@example.invalid")
    let b = CommentMember(userID: "123456AC-6A12-48AB-B5CD-25CFCC1258FA", email: a.email)
    let c = CommentMember(userID: UUID().uuidString, email: "min@other.invalid")
    let input = composer.input
    let here = NSRange(location: NSNotFound, length: 0)
    func show(_ people: [CommentMember]) {
        composer.setMembers(people, userID: me, local: false)
    }
    func start() {
        composer.restore(CommentDraft(), reply: true)
        show([a, b])
        input.insertText("@min", replacementRange: here)
        composer.step(1)
    }

    start()
    let buttons = composer.mentionChoices
    precondition(buttons.map(\.title) == [a.email + " · 123456AB", b.email + " · 123456AC"])
    show([b, c, a])
    _ = buttons[1].sendAction(buttons[1].action, to: buttons[1].target)
    precondition(composer.draft.mentions.isEmpty)
    composer.confirm()
    precondition(composer.draft.mentions == [b.userID])

    // A changed directory, including an intermediate empty result, cannot silently retarget a pick.
    for command in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:))] {
        start()
        show([])
        show([a])
        show([c, a])
        input.doCommand(by: command)
        precondition(input.string == "@min" && composer.draft.mentions.isEmpty && !composer.send.isEnabled)
        input.doCommand(by: #selector(NSResponder.moveDown(_:)))
        input.doCommand(by: command)
        precondition(composer.draft.mentions == [c.userID])
    }
    start()
    show([a])
    input.insertText("@ex", replacementRange: here)
    composer.confirm()
    precondition(composer.draft.mentions == [a.userID])
    checkShareSelection([a, b, c], me: me)
}

@MainActor
private func checkShareSelection(_ people: [CommentMember], me: String) {
    let view = MemberListView()
    view.editable = true
    let members = people.map { ShareMember(userID: $0.userID, email: $0.email, role: .viewer) }
    view.show(members, current: me)
    let table = view.documentView as! NSTableView
    let cells = members.indices.map { view.tableView(table, viewFor: nil, row: $0) as! NSTableCellView }
    let labels = cells.map { $0.textField!.stringValue }
    precondition(Set(labels).count == members.count && labels.last == members.last?.email)
    let controls = cells.compactMap { $0.subviews.compactMap { $0 as? NSPopUpButton }.first }
    precondition(Set(controls.compactMap { $0.accessibilityLabel() }).count == members.count)
    var changes = [String]()
    view.onChange = { member, _ in changes.append(member.userID) }
    let menu = controls[0]
    checkAppFont(menu.font, size: NSFont.systemFontSize, hangul: "NanumSquareNeo-bRg")
    menu.selectItem(at: 1)
    _ = menu.sendAction(menu.action, to: menu.target)
    precondition(changes == [members[0].userID])
    view.show(Array(members.dropFirst()), current: me)
    menu.selectItem(at: 1)
    _ = menu.sendAction(menu.action, to: menu.target)
    precondition(changes == [members[0].userID])
}
