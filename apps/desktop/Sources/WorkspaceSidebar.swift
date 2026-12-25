import AppKit
import UniformTypeIdentifiers

private final class SidebarItem: NSObject {
    var entry: WorkspaceEntry
    var expandedChildren: Set<String> = []

    init(_ entry: WorkspaceEntry) {
        self.entry = entry
    }
}

private final class SidebarTree: NSOutlineView {
    weak var sidebar: WorkspaceSidebar?

    override func resetCursorRects() {
        super.resetCursorRects()
        guard numberOfRows > 0 else { return }
        let rows = rect(ofRow: 0).union(rect(ofRow: numberOfRows - 1)).intersection(visibleRect)
        if !rows.isEmpty { addCursorRect(rows, cursor: .pointingHand) }
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\r" || event.charactersIgnoringModifiers == "\u{3}" {
            sidebar?.activate(row: selectedRow, openFile: true)
            return
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let index = event.type == .keyDown ? selectedRow : row(at: convert(event.locationInWindow, from: nil))
        return sidebar?.contextMenu(row: index)
    }
}

final class WorkspaceSidebar: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var onAction: ((WorkspaceAction, WorkspaceEntry?) -> Void)?
    var selection: WorkspaceEntry? { item(at: tree.selectedRow)?.entry }

    private let tree = SidebarTree()
    private var currentID: String?
    private var items: [String: SidebarItem] = [:]
    private var children: [String?: [SidebarItem]] = [:]

    init(name: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 232, height: 600))
        let background = NSVisualEffectView(frame: bounds)
        background.autoresizingMask = [.width, .height]
        background.material = .sidebar
        background.blendingMode = .behindWindow
        addSubview(background)

        let title = WorkspaceButton(title: name, target: self, action: #selector(selectRoot))
        title.isBordered = false
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.alignment = .left
        title.cell?.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.toolTip = "\(name) 최상위 선택"
        title.setAccessibilityLabel(title.toolTip)

        let add = WorkspaceButton(title: "", target: self, action: #selector(showAddMenu(_:)))
        add.isBordered = false
        add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        add.imagePosition = .imageOnly
        add.toolTip = "항목 추가"
        add.setAccessibilityLabel("항목 추가")

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = tree
        for view in [title, add, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            title.centerYAnchor.constraint(equalTo: add.centerYAnchor),
            title.trailingAnchor.constraint(equalTo: add.leadingAnchor, constant: -6),
            add.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            add.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            add.widthAnchor.constraint(equalToConstant: 26),
            add.heightAnchor.constraint(equalToConstant: 26),
            scroll.topAnchor.constraint(equalTo: add.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry"))
        column.resizingMask = .autoresizingMask
        column.minWidth = 0
        tree.addTableColumn(column)
        tree.outlineTableColumn = column
        tree.headerView = nil
        tree.style = .inset
        tree.backgroundColor = .clear
        tree.rowHeight = 26
        tree.indentationPerLevel = 13
        tree.allowsEmptySelection = true
        tree.setAccessibilityLabel("워크스페이스 탐색기")
        tree.sidebar = self
        tree.dataSource = self
        tree.delegate = self
        tree.target = self
        tree.action = #selector(click)
        tree.doubleAction = #selector(doubleClick)
    }

    required init?(coder: NSCoder) { nil }

    func reload(_ entries: [WorkspaceEntry], currentID: String?, selectID: String?) {
        let selectedID = selectID ?? selection?.id
        self.currentID = currentID
        // NSOutlineView tracks visible expanded folders by object identity.
        var next: [String: SidebarItem] = [:]
        next.reserveCapacity(entries.count)
        for entry in entries {
            let item = items[entry.id] ?? SidebarItem(entry)
            item.entry = entry
            next[entry.id] = item
        }
        items = next
        let ordered = items.values.sorted { a, b in
            let l = a.entry, r = b.entry
            if (l.kind == .folder) != (r.kind == .folder) { return l.kind == .folder }
            let order = l.name.localizedStandardCompare(r.name)
            return order == .orderedSame ? l.id < r.id : order == .orderedAscending
        }
        children = Dictionary(grouping: ordered) { $0.entry.parent }
        tree.reloadData()
        fitColumn()
        guard let selectedID, let item = items[selectedID] else {
            tree.deselectAll(nil)
            return
        }
        if selectID != nil {
            var path: [SidebarItem] = []
            var parent = item.entry.parent
            while let id = parent, let folder = items[id], path.count < items.count {
                path.append(folder)
                parent = folder.entry.parent
            }
            for folder in path.reversed() { tree.expandItem(folder) }
        }
        let row = tree.row(forItem: item)
        guard row >= 0 else {
            tree.deselectAll(nil)
            return
        }
        tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        if selectID != nil {
            // Reveal the disclosure button and the start of the name even in a deep folder.
            let cell = tree.frameOfCell(atColumn: 0, row: row)
            tree.scrollToVisible(NSRect(x: max(0, cell.minX - 25), y: cell.minY, width: 135, height: cell.height))
        }
    }

    private func item(at row: Int) -> SidebarItem? {
        guard row >= 0, row < tree.numberOfRows else { return nil }
        return tree.item(atRow: row) as? SidebarItem
    }

    private func children(of item: Any?) -> [SidebarItem] {
        children[(item as? SidebarItem)?.entry.id] ?? []
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        children(of: item).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        children(of: item)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? SidebarItem)?.entry.kind == .folder
    }

    // Reloading while a parent is collapsed loses AppKit's record of hidden expansions.
    func outlineViewItemWillCollapse(_ notification: Notification) {
        guard let item = notification.userInfo?["NSObject"] as? SidebarItem else { return }
        item.expandedChildren = Set(children(of: item).filter { tree.isItemExpanded($0) }.map { $0.entry.id })
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard let item = notification.userInfo?["NSObject"] as? SidebarItem else { return }
        for child in children(of: item) where item.expandedChildren.contains(child.entry.id) {
            tree.expandItem(child)
        }
        item.expandedChildren.removeAll()
        fitColumn()
    }

    func outlineViewItemDidCollapse(_ notification: Notification) { fitColumn() }

    private func fitColumn() {
        guard let column = tree.outlineTableColumn else { return }
        let depth = (0..<tree.numberOfRows).reduce(0) { max($0, tree.level(forRow: $1)) }
        column.minWidth = 120 + CGFloat(depth) * tree.indentationPerLevel
        tree.sizeLastColumnToFit()
        tree.tile()
        tree.window?.invalidateCursorRects(for: tree)
    }

    func outlineView(_ outlineView: NSOutlineView, objectValueFor tableColumn: NSTableColumn?, byItem item: Any?) -> Any? {
        (item as? SidebarItem)?.entry.name
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let entry = (item as? SidebarItem)?.entry else { return nil }
        let cell = tree.makeView(withIdentifier: SidebarCell.key, owner: self) as? SidebarCell ?? SidebarCell()
        cell.show(entry, current: currentID == entry.id)
        return cell
    }

    @objc private func selectRoot() {
        tree.deselectAll(nil)
        window?.makeFirstResponder(tree)
    }

    @objc private func click() {
        activate(row: tree.clickedRow, openFile: false)
    }

    @objc private func doubleClick() {
        if item(at: tree.clickedRow)?.entry.kind == .file { activate(row: tree.clickedRow, openFile: true) }
    }

    fileprivate func activate(row: Int, openFile: Bool) {
        guard let item = item(at: row) else { return }
        switch item.entry.kind {
        case .folder:
            if tree.isItemExpanded(item) { tree.collapseItem(item) }
            else { tree.expandItem(item) }
        case .document:
            onAction?(.open, item.entry)
        case .file:
            if openFile { onAction?(.open, item.entry) }
        }
    }

    @objc private func showAddMenu(_ sender: NSButton) {
        menu(for: selection, adding: true).popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    fileprivate func contextMenu(row: Int) -> NSMenu {
        menu(for: item(at: row)?.entry, adding: false)
    }

    private struct Command {
        let action: WorkspaceAction
        let entry: WorkspaceEntry?
    }

    private func menu(for entry: WorkspaceEntry?, adding: Bool) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ symbol: String, _ action: WorkspaceAction, enabled: Bool = true) {
            let option = menu.addItem(withTitle: title, action: #selector(invoke(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = Command(action: action, entry: entry)
            option.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            option.isEnabled = enabled
        }
        if !adding, let entry {
            if entry.kind != .folder { add("열기", "arrow.up.forward.square", .open) }
            if entry.kind == .file {
                add("파일 교체…", "arrow.triangle.2.circlepath", .replaceFile)
                menu.addItem(.separator())
                add("현재 문서에 첨부", "paperclip", .attach, enabled: currentID != nil)
                add("최신 파일 링크 삽입", "link", .link, enabled: currentID != nil)
            }
            if entry.kind != .folder { menu.addItem(.separator()) }
            add("이름 변경…", "pencil", .rename)
            add("이동…", "folder", .move)
            menu.addItem(.separator())
        }
        add("새 문서…", "square.and.pencil", .newDocument)
        add("새 폴더…", "folder.badge.plus", .newFolder)
        add("파일 추가…", "plus.rectangle.on.folder", .addFile)
        add("문서 가져오기…", "square.and.arrow.down", .importOutline)
        return menu
    }

    @objc private func invoke(_ item: NSMenuItem) {
        guard let command = item.representedObject as? Command else { return }
        onAction?(command.action, command.entry)
    }
}

private final class SidebarCell: NSTableCellView {
    static let key = NSUserInterfaceItemIdentifier("WorkspaceSidebarCell")

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 180, height: 26))
        identifier = Self.key
        let icon = NSImageView()
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        imageView = icon
        textField = label
        addSubview(icon)
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        imageView?.frame = NSRect(x: 0, y: bounds.midY - 9, width: 18, height: 18)
        textField?.frame = NSRect(x: 24, y: bounds.midY - 9, width: max(0, bounds.width - 26), height: 18)
    }

    func show(_ entry: WorkspaceEntry, current: Bool) {
        let symbol: String
        switch entry.kind {
        case .folder: symbol = "folder"
        case .document: symbol = current ? "doc.text.fill" : "doc.text"
        case .file:
            let type = UTType(filenameExtension: (entry.name as NSString).pathExtension)
            if type?.conforms(to: .image) == true { symbol = "photo" }
            else if type?.conforms(to: .audio) == true { symbol = "waveform" }
            else { symbol = "doc" }
        }
        imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        imageView?.contentTintColor = current || entry.kind == .folder ? .controlAccentColor : .secondaryLabelColor
        textField?.stringValue = entry.name
        textField?.font = .systemFont(ofSize: 13, weight: current ? .semibold : .regular)
        toolTip = entry.name
        setAccessibilityLabel(current ? "\(entry.name), 현재 문서" : entry.name)
    }
}
