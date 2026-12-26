import AppKit

@MainActor
final class MemberListView: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private var current = ""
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

    func show(_ list: [ShareMember], current: String) {
        self.current = current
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
        let label = member.email + (member.userID == current ? " (나)" : "")
        let right: NSView
        if editable, !member.readOnly {
            let button = NSPopUpButton()
            button.addItems(withTitles: [CollaborationRole.viewer.title, CollaborationRole.editor.title])
            button.menu?.addItem(.separator())
            button.addItem(withTitle: "권한 삭제…")
            button.selectItem(at: member.role == .viewer ? 0 : 1)
            button.setAccessibilityLabel(member.email + " 권한")
            button.tag = index
            button.target = self
            button.action = #selector(change(_:))
            right = button
        } else {
            let inherited = member.inherited == true && member.role != .owner
            let role = NSTextField(labelWithString: (inherited ? "공간 · " : "") + member.role.title)
            role.textColor = .secondaryLabelColor
            role.alignment = .right
            role.font = .systemFont(ofSize: 12)
            right = role
        }
        return MemberCell(label, initial: person.initial, color: colors[member.userID] ?? person.color, right: right)
    }

    @objc private func change(_ sender: NSPopUpButton) {
        guard editable, members.indices.contains(sender.tag) else { return }
        let member = members[sender.tag]
        let selected = sender.indexOfSelectedItem
        sender.selectItem(at: member.role == .viewer ? 0 : 1)
        let role: CollaborationRole? = selected == 0 ? .viewer : (selected == 1 ? .editor : nil)
        if member.role != role { onChange?(member, role) }
    }
}

private final class MemberCell: NSTableCellView {
    private let right: NSView
    private let initial: String
    private let color: NSColor

    init(_ email: String, initial: String, color: NSColor, right: NSView) {
        self.right = right
        self.initial = initial
        self.color = color
        super.init(frame: .zero)
        let label = NSTextField(labelWithString: email)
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
        let badge = NSRect(x: 3, y: bounds.midY - 13, width: 26, height: 26)
        color.setFill()
        NSBezierPath(ovalIn: badge).fill()
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                                                    .foregroundColor: NSColor.white]
        let size = initial.size(withAttributes: style)
        let point = NSPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2)
        initial.draw(at: point, withAttributes: style)
    }
}
