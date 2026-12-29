import AppKit

final class ShortcutTable: NSView, NSTableViewDataSource, NSTableViewDelegate {
    let center: DesktopCommandCenter
    let list = ShortcutList()
    private let scroll = AppScrollView(frame: .zero)
    private let headers = ["명령", "단축키", "when", "출처"].map { NSTextField.r6Label($0) }
    private let headerHeight: CGFloat = 30
    private let empty = NSTextField.r6Label("일치하는 명령이 없습니다.")
    private(set) var items: [DesktopCommand] = []
    private var matchingIDs: Set<String> = []
    private(set) var whenCell: ShortcutWhenCell?
    private var drafts: [(command: DesktopCommand, text: String)] = []
    var editingWhen: Bool { whenCell != nil }
    var selectedID: String? { selected?.id }
    var selected: DesktopCommand? { items.indices.contains(list.selectedRow) ? items[list.selectedRow] : nil }
    var onEdit: ((DesktopCommand) -> Void)?
    var onAdd: ((DesktopCommand) -> Void)?
    var onEndWhen: (() -> Void)?
    var onRemove: ((DesktopCommand) -> Void)?
    var onReset: ((DesktopCommand) -> Void)?
    var onShowSame: ((DesktopCommand) -> Void)?
    var onSearch: (() -> Void)?
    var onClose: (() -> Void)?
    override var isFlipped: Bool { true }

    private let action = NSTableColumn(identifier: .init("action"))
    private let name = NSTableColumn(identifier: .init("command"))
    private let shortcut = NSTableColumn(identifier: .init("shortcut"))
    private let condition = NSTableColumn(identifier: .init("when"))
    private let source = NSTableColumn(identifier: .init("source"))

    init(center: DesktopCommandCenter) {
        self.center = center
        super.init(frame: .zero)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        list.style = .fullWidth
        list.backgroundColor = .clear
        list.intercellSpacing = .zero
        list.allowsMultipleSelection = false
        list.allowsColumnReordering = false
        list.allowsColumnResizing = false
        list.columnAutoresizingStyle = .noColumnAutoresizing
        list.headerView = nil
        for (column, header) in zip([name, shortcut, condition, source], headers) {
            column.title = header.stringValue
            header.font = .r6Font(ofSize: 12, weight: .semibold)
            header.textColor = .padoSecondary
            addSubview(header)
        }
        for column in [action, name, shortcut, condition, source] {
            column.minWidth = 0
            column.isEditable = false
            list.addTableColumn(column)
        }
        list.owner = self
        list.dataSource = self
        list.delegate = self
        list.target = self
        list.doubleAction = #selector(doubleClick)
        list.setAccessibilityLabel("키보드 단축키")
        list.setAccessibilityHelp("화살표로 행을 선택하고 Return으로 단축키를 변경하거나 ⇧Return으로 추가합니다. 조건은 행 메뉴에서 변경합니다.")
        scroll.documentView = list
        addSubview(scroll)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        addSubview(empty)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        scroll.frame = bounds.divided(atDistance: headerHeight, from: .minYEdge).remainder
        let width = scroll.contentSize.width
        action.width = width < 650 ? 48 : 56
        shortcut.width = min(218, floor(width * 0.27))
        let conditionWidth = floor(width * 0.24)
        if condition.width != conditionWidth {
            condition.width = conditionWidth
            if let whenCell, !whenCell.message.isHidden { resizeWhen(whenCell) }
        }
        source.width = width < 650 ? 56 : 72
        name.width = max(0, width - action.width - shortcut.width - condition.width - source.width)
        let start = scroll.contentView.frame.minX
        for (index, header) in headers.enumerated() {
            let rect = list.rect(ofColumn: index + 1)
            header.frame = NSRect(x: start + rect.minX + 5, y: 6, width: max(0, rect.width - 10), height: 18)
        }
        empty.frame = NSRect(x: 0, y: scroll.frame.midY - 10, width: bounds.width, height: 20)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.padoInk.withAlphaComponent(0.04).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: headerHeight).fill()
        NSColor.padoSeparator.setFill()
        NSRect(x: 0, y: headerHeight - 1, width: bounds.width, height: 1).fill()
    }

    func show(_ commands: [DesktopCommand], selecting id: String?, query: String = "",
              preferred: DesktopCommand? = nil) {
        let prior = selected
        let row = preferred.flatMap { commands.firstIndex(of: $0) }
            ?? prior.flatMap { $0.id == id ? commands.firstIndex(of: $0) : nil }
            ?? id.flatMap { id in commands.firstIndex { $0.id == id } }
        if let whenCell { pauseWhen(whenCell, notify: false) }
        drafts.removeAll { !center.editorCommands.contains($0.command) }
        items = commands
        let search = ShortcutSearch(query)
        matchingIDs = Set(commands.compactMap { search.showsID(for: $0) ? $0.id : nil })
        list.reloadData()
        empty.isHidden = !commands.isEmpty
        if let row {
            select(row)
        } else {
            list.deselectAll(nil)
            list.scroll(.zero)
        }
        needsLayout = true
    }

    func focusSelection() {
        guard !items.isEmpty else { onSearch?(); return }
        focus(selected == nil ? 0 : list.selectedRow)
    }

    func focus(_ row: Int) {
        guard items.indices.contains(row) else { return }
        let command = items[row]
        guard let window,
              (window.firstResponder as? NSTextInputClient)?.hasMarkedText() != true,
              window.makeFirstResponder(list) else { return }
        if let whenCell { pauseWhen(whenCell) }
        if let index = items.firstIndex(of: command) { select(index) }
    }

    private func select(_ row: Int) {
        list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        list.scrollRowToVisible(row)
    }

    func beginWhen(_ command: DesktopCommand) {
        let row = list.selectedRow
        let column = list.column(withIdentifier: condition.identifier)
        guard selected == command, column >= 0, !editingWhen else { return }
        let text = drafts.first { $0.command == command }?.text ?? command.when
        let cell = ShortcutWhenCell(command: command, text: text, owner: self)
        whenCell = cell
        list.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: column))
        resizeWhen(cell)
        guard list.view(atColumn: column, row: row, makeIfNecessary: true) === cell,
              window?.makeFirstResponder(cell.field) == true else { pauseWhen(cell); return }
        cell.field.selectText(nil)
    }

    func resizeWhen(_ cell: ShortcutWhenCell) {
        guard whenCell === cell, let row = items.firstIndex(of: cell.command) else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            list.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row))
        }
        list.scrollRowToVisible(row)
    }

    func pauseWhen(_ cell: ShortcutWhenCell, notify: Bool = true) {
        guard whenCell === cell else { return }
        let text = cell.field.currentEditor()?.string ?? cell.field.stringValue
        drafts.removeAll { $0.command == cell.command }
        if text != cell.command.when, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drafts.append((cell.command, text))
        }
        whenCell = nil
        if notify { onEndWhen?() }
    }

    func cancelWhen() {
        guard let whenCell, !whenCell.composing else { return }
        finishWhen(whenCell)
    }

    func finishWhen(_ cell: ShortcutWhenCell, saved: String? = nil) {
        guard whenCell === cell else { return }
        whenCell = nil
        drafts.removeAll { $0.command == cell.command }
        window?.makeFirstResponder(list)
        onEndWhen?()
        // A command can have the same key under several conditions.
        if let saved, let row = items.firstIndex(where: {
            $0.id == cell.command.id && $0.shortcut == cell.command.shortcut && $0.when == saved
        }) { select(row) }
    }

    @objc private func doubleClick() {
        let row = list.clickedRow
        let column = list.clickedColumn
        guard items.indices.contains(row), list.tableColumns.indices.contains(column) else { return }
        editAfterClick(items[row], action: list.tableColumns[column] === condition ? .changeWhen : .edit)
    }

    func editAfterClick(_ command: DesktopCommand, action: Action = .edit) {
        // AppKit may assign table focus after the click action, blurring a newly opened recorder.
        Task { @MainActor [weak self] in
            guard let self, window?.isKeyWindow == true, !isHiddenOrHasHiddenAncestor else { return }
            perform(action, on: command)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard items.indices.contains(row) else { return 24 }
        let height: CGFloat = matchingIDs.contains(items[row].id) ? 40 : 24
        guard let whenCell, whenCell.command == items[row] else { return height }
        return max(height, whenCell.height(for: condition.width))
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let key = NSUserInterfaceItemIdentifier("shortcutRow")
        let view = list.makeView(withIdentifier: key, owner: self) as? ShortcutTableRow ?? ShortcutTableRow()
        view.identifier = key
        return view
    }

    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        (rowView as? ShortcutTableRow)?.restoreHover()
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let column, items.indices.contains(row) else { return nil }
        let command = items[row]
        if column === condition, let whenCell, whenCell.command == command { return whenCell }
        let reused = list.makeView(withIdentifier: column.identifier, owner: self)
        let cell: NSTableCellView
        if column === action {
            let button = reused as? ShortcutEditCell ?? ShortcutEditCell()
            button.show(command, in: self)
            cell = button
        } else if column === shortcut {
            let keys = reused as? ShortcutKeyCell ?? ShortcutKeyCell()
            keys.show(command.shortcut)
            cell = keys
        } else {
            let text = reused as? ShortcutTextCell ?? ShortcutTextCell()
            if column === name {
                text.show(command.shortcutTitle, id: command.id, showsID: matchingIDs.contains(command.id))
            } else if column === condition {
                let draft = drafts.first { $0.command == command }
                text.showCondition(command, draft: draft?.text)
            } else {
                let status = command.isUserBinding ? "사용자" : "기본"
                text.show(center.isConfigurable(command.id) ? status : "고정")
            }
            cell = text
        }
        cell.identifier = column.identifier
        return cell
    }
}
