import AppKit

@MainActor
final class MemberListView: AppScrollView, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private var current = ""
    private var parentScope = ""
    private(set) var members: [ShareMember] = []
    var colors = [String: NSColor]()
    var editable = false {
        didSet { if oldValue != editable { table.reloadData() } }
    }
    var onChange: ((ShareMember, CollaborationRole?) -> Void)?

    init() {
        super.init(frame: .zero)
        hasVerticalScroller = true
        autohidesScrollers = true
        drawsBackground = false
        table.headerView = nil
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.rowHeight = 42
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.intercellSpacing = .zero
        table.addTableColumn(NSTableColumn(identifier: .init("member")))
        table.delegate = self
        table.dataSource = self
        table.setAccessibilityLabel("액세스 권한이 있는 사람")
        documentView = table
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        table.sizeLastColumnToFit()
    }

    func show(_ list: [ShareMember], current: String, document: Bool = false) {
        self.current = current
        parentScope = document ? "공간 · " : "조직 · "
        members = list
        table.reloadData()
        if !list.isEmpty { table.scrollRowToVisible(0) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { members.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row index: Int) -> NSView? {
        guard members.indices.contains(index) else { return nil }
        let member = members[index]
        let person = PresencePerson(clientID: member.userID, userID: member.userID, email: member.email,
                                    role: member.role.rawValue)
        let label = member.accountLabel(in: members) + (member.userID == current ? " (나)" : "")
        let right: NSView
        if editable, !member.readOnly {
            let button = NSPopUpButton()
            button.font = .r6Font()
            button.addItems(withTitles: [CollaborationRole.viewer.title, CollaborationRole.editor.title])
            button.menu?.addItem(.separator())
            button.addItem(withTitle: "권한 삭제…")
            button.selectItem(at: member.role == .viewer ? 0 : 1)
            button.setAccessibilityLabel(label + " 권한")
            button.identifier = NSUserInterfaceItemIdentifier(member.userID)
            button.tag = index
            button.target = self
            button.action = #selector(change(_:))
            right = button
        } else {
            let inherited = member.inherited == true && member.role != .owner
            let role = NSTextField(labelWithString: (inherited ? parentScope : "") + member.role.title)
            role.textColor = .secondaryLabelColor
            role.alignment = .right
            role.font = .r6Font(ofSize: 12)
            right = role
        }
        return MemberCell(label, person: person, color: colors[member.userID] ?? person.color, right: right)
    }

    @objc private func change(_ sender: NSPopUpButton) {
        guard editable, members.indices.contains(sender.tag) else { return }
        let member = members[sender.tag]
        guard sender.identifier?.rawValue == member.userID, !member.readOnly else { return }
        let selected = sender.indexOfSelectedItem
        sender.selectItem(at: member.role == .viewer ? 0 : 1)
        let role: CollaborationRole? = selected == 0 ? .viewer : (selected == 1 ? .editor : nil)
        if member.role != role { onChange?(member, role) }
    }
}

private final class MemberCell: NSTableCellView {
    private let right: NSView
    private let person: PresencePerson
    private let color: NSColor

    init(_ email: String, person: PresencePerson, color: NSColor, right: NSView) {
        self.right = right
        self.person = person
        self.color = color
        super.init(frame: .zero)
        let label = NSTextField.r6Label(email)
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = email
        textField = label
        addSubview(label)
        addSubview(right)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let menu = right is NSPopUpButton
        right.frame = NSRect(x: bounds.maxX - 115, y: bounds.midY - (menu ? 14 : 9),
                             width: menu ? 114 : 109, height: menu ? 28 : 18)
        textField?.frame = NSRect(x: 39, y: bounds.midY - 9, width: max(0, right.frame.minX - 46), height: 18)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        person.drawBadge(in: NSRect(x: 3, y: bounds.midY - 13, width: 26, height: 26), color: color)
    }
}
