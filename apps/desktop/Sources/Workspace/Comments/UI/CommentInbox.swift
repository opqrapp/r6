import AppKit

@MainActor
final class CommentInbox: NSView {
    var onOpen: ((String, String) -> Void)? {
        get { list.onOpen }
        set { list.onOpen = newValue }
    }

    let list = CommentInboxList()
    private let scroll = AppScrollView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private var threads = [CommentThread]()
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        status.font = .r6Font(ofSize: 13)
        status.maximumNumberOfLines = 5
        addSubview(scroll)
        addSubview(status)
        update(threads: [], names: [:], error: nil)
    }

    required init?(coder: NSCoder) { nil }

    func update(threads: [CommentThread], names: [String: String], error: String?) {
        // A pane or focus change can redraw the rail without any new comments.
        if self.threads != threads || list.names != names {
            self.threads = threads
            let items = threads.compactMap { names[$0.documentID] == nil ? nil : $0.inboxItem }
            list.show(items.sorted { $0.latest.order > $1.latest.order }, names: names)
        }
        let empty = "아직 할당된 일이나 멘션, 답글이 없습니다."
        let text = error ?? (list.items.isEmpty ? empty : "")
        status.textColor = error == nil ? .secondaryLabelColor : .systemRed
        guard status.stringValue != text else { return }
        status.stringValue = text
        status.toolTip = text
        status.isHidden = text.isEmpty
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = max(0, bounds.width - 24)
        let size = status.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 110))
        let height = status.isHidden ? 0 : min(110, ceil(size?.height ?? 18))
        status.frame = NSRect(x: 12, y: 8, width: width, height: height)
        let top = status.isHidden ? 0 : status.frame.maxY + 8
        scroll.frame = NSRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
        list.sizeLastColumnToFit()
    }
}

/// Selection and scroll position belong to conversations, even when their previews change.
final class CommentInboxList: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    var onOpen: ((String, String) -> Void)?
    private(set) var items = [CommentInboxItem]()
    fileprivate private(set) var names = [String: String]()
    private var selected: CommentInboxItem? { items.indices.contains(selectedRow) ? items[selectedRow] : nil }

    init() {
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: .init("inbox"))
        column.minWidth = 0
        column.resizingMask = .autoresizingMask
        addTableColumn(column)
        headerView = nil
        style = .inset
        rowHeight = 108
        backgroundColor = .clear
        intercellSpacing = .zero
        allowsEmptySelection = true
        dataSource = self
        delegate = self
        target = self
        action = #selector(clicked)
        setAccessibilityLabel("인박스")
    }

    required init?(coder: NSCoder) { nil }

    fileprivate func show(_ next: [CommentInboxItem], names: [String: String]) {
        guard items != next || self.names != names else { return }
        let selection = selected?.threadID
        let first = rows(in: visibleRect).location
        var origin = visibleRect.origin
        let anchor = origin.y > 0 && items.indices.contains(first) ? items[first].threadID : nil
        let offset = anchor == nil ? 0 : origin.y - rect(ofRow: first).minY
        items = next
        self.names = names
        reloadData()
        if let selection, let index = items.firstIndex(where: { $0.threadID == selection }) {
            selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            deselectAll(nil)
        }
        if let anchor, let index = items.firstIndex(where: { $0.threadID == anchor }) {
            origin.y = rect(ofRow: index).minY + offset
        }
        scroll(origin)
        assert(numberOfRows == items.count)
    }

    func activate() {
        guard let selected else { return }
        onOpen?(selected.threadID, selected.message.id)
    }

    @objc private func clicked() {
        guard items.indices.contains(clickedRow) else { return }
        let item = items[clickedRow]
        // Wait for AppKit to finish setting table focus before moving to the target document.
        Task { @MainActor [weak self] in
            guard let self, selected?.threadID == item.threadID, selected?.message.id == item.message.id else { return }
            activate()
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { activate() }
        else { super.keyDown(with: event) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard items.indices.contains(row), let document = names[items[row].documentID] else { return nil }
        let cell = makeView(withIdentifier: InboxCell.key, owner: self) as? InboxCell ?? InboxCell()
        cell.show(items[row], document: document)
        return cell
    }
}

private final class InboxCell: NSTableCellView {
    static let key = NSUserInterfaceItemIdentifier("InboxCell")
    private let reason = NSTextField(labelWithString: "")
    private let time = NSTextField(labelWithString: "")
    private let title = NSTextField(labelWithString: "")
    private let author = NSTextField(labelWithString: "")
    private let preview = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = Self.key
        for label in [reason, time, title, author] {
            label.maximumNumberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        reason.font = .r6Font(ofSize: 12, weight: .medium)
        time.font = .r6Font(ofSize: 11)
        time.textColor = .secondaryLabelColor
        time.alignment = .right
        title.font = .r6Font(ofSize: 14, weight: .semibold)
        author.font = .r6Font(ofSize: 12)
        author.textColor = .secondaryLabelColor
        author.lineBreakMode = .byTruncatingMiddle
        preview.font = .r6Font(ofSize: 13)
        preview.maximumNumberOfLines = 2
        preview.cell?.truncatesLastVisibleLine = true
        addSubview(preview)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ item: CommentInboxItem, document: String) {
        let kind = item.assignedQuote != nil ? "내게 할당" : (item.mention ? "@멘션" : "답글")
        let label = item.resolved ? kind + " · 해결됨" : kind
        reason.stringValue = item.unread ? "● " + label : label
        reason.textColor = item.unread ? .controlAccentColor : .secondaryLabelColor
        let date = item.latest.date
        time.stringValue = date.timeIntervalSinceNow > -60 ? "방금" :
            date.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated).locale(Locale(identifier: "ko_KR")))
        time.toolTip = date.formatted(date: .long, time: .standard)
        title.stringValue = document
        let message = item.message
        let name = message.authorEmail.isEmpty ? "멤버" : message.authorEmail
        author.stringValue = message.isAgent ? "AI · " + name : name
        preview.stringValue = message.id == item.threadID ? item.assignedQuote ?? message.body : message.body
        let status = item.unread ? "읽지 않음 · " + label : label
        toolTip = [status, document, author.stringValue, preview.stringValue].joined(separator: " · ")
        setAccessibilityLabel(toolTip)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = max(0, bounds.width - 8)
        let available = max(0, width - reason.fittingSize.width - 6)
        let when = min(time.fittingSize.width, available)
        reason.frame = NSRect(x: 4, y: 86, width: max(0, width - when), height: 17)
        time.frame = NSRect(x: 4 + width - when, y: 86, width: when, height: 16)
        title.frame = NSRect(x: 4, y: 65, width: width, height: 19)
        author.frame = NSRect(x: 4, y: 46, width: width, height: 17)
        preview.frame = NSRect(x: 4, y: 6, width: width, height: 37)
    }
}
