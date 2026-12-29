import AppKit

/// The editor's coordinates are flipped. A very short pane can fit a single choice beside the query.
struct RowRequestPlacement {
    static let rowHeight: CGFloat = 28
    let frame: NSRect
    let rows: Int

    init?(viewport: NSRect, query: NSRect, count: Int) {
        let area = viewport.insetBy(dx: 4, dy: 4)
        guard area.width >= 96, area.height >= Self.rowHeight + 8, viewport.intersects(query) else { return nil }
        let below = floor(area.maxY - query.maxY - 4)
        let above = floor(query.minY - area.minY - 4)
        let room = max(below, above)
        if room >= Self.rowHeight + 8 {
            rows = min(max(1, count), 6, Int((room - 8) / Self.rowHeight))
            let width = min(area.width, 310)
            let height = CGFloat(rows) * Self.rowHeight + 8
            let x = min(max(area.minX, query.minX.rounded()), area.maxX - width)
            let y = height <= below ? ceil(query.maxY + 4) : floor(query.minY - height - 4)
            frame = NSRect(x: x, y: y, width: width, height: height)
        } else {
            let left = floor(query.minX - area.minX - 6)
            let right = floor(area.maxX - query.maxX - 6)
            let width = min(310, max(left, right))
            guard width >= 96 else { return nil }
            rows = 1
            let height = Self.rowHeight + 8
            let x = right >= left ? area.maxX - right : area.minX + left - width
            let y = min(max(area.minY, query.midY - height / 2), area.maxY - height)
            frame = NSRect(x: x, y: y, width: width, height: height)
        }
        assert(viewport.contains(frame) && !query.intersects(frame))
    }
}

/// Non-focusable suggestions above or below the caret, clipped to the current editing pane.
final class RowRequestPicker: NSView {
    let start: Int
    private var matches = [CommentMention]()
    private var directory = [CommentMember]()
    private var selected: Int?
    private var limit = 0
    private(set) var buttons = [WorkspaceButton]()
    private let empty = NSTextField(labelWithString: "일치하는 사람이나 에이전트 없음")
    override var isFlipped: Bool { true }

    init(in editor: OutlineEditor, at start: Int) {
        self.start = start
        super.init(frame: .zero)
        empty.font = .r6Font(ofSize: 12)
        empty.textColor = .secondaryLabelColor
        empty.lineBreakMode = .byTruncatingTail
        addSubview(empty)
        if let clip = editor.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(reposition), name: name, object: clip)
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    func show(_ matches: [CommentMention], selected: Int?, directory: [CommentMember]) {
        assert(selected.map { matches.indices.contains($0) } ?? true)
        self.matches = matches
        self.selected = selected
        self.directory = directory
        limit = 0
        if let editor = superview as? OutlineEditor,
           let caret = editor.presenceCaret(at: editor.selectedRange().location, affinity: editor.selectionAffinity),
           !editor.visibleRect.contains(caret) {
            editor.scrollRangeToVisible(editor.selectedRange())
        }
        reposition()
        guard let editor = superview as? OutlineEditor else { return }
        let label = buttons.first { $0.tag == selected }?.title
            ?? (matches.isEmpty ? empty.stringValue : "멤버가 바뀌었습니다. ↑↓로 다시 선택하세요.")
        NSAccessibility.post(element: editor, notification: .announcementRequested,
                             userInfo: [.announcement: label, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    private func populate() {
        buttons.forEach { $0.removeFromSuperview() }
        buttons.removeAll(keepingCapacity: true)
        empty.isHidden = !matches.isEmpty
        let first = max(0, (selected ?? 0) - limit + 1)
        for i in matches.indices.dropFirst(first).prefix(limit) {
            let member = matches[i].member
            let label = member.accountLabel(in: directory)
            let title = label + (member.isAgent ? "  ·  AI 요청…" : "  ·  할당")
            let item = WorkspaceButton(title, target: self, action: #selector(choose(_:)))
            item.refusesFirstResponder = true
            item.isBordered = false
            item.tag = i
            item.toolTip = title
            item.setAccessibilityLabel(title + (i == selected ? " · 선택됨" : ""))
            item.setAccessibilityHelp(member.isAgent ? "요청을 작성합니다." : "이 사람의 인박스에 바로 할당합니다.")
            item.font = .r6Font(ofSize: 13, weight: i == selected ? .semibold : .regular)
            item.cell?.lineBreakMode = .byTruncatingMiddle
            item.alignment = .left
            item.imagePosition = .imageLeading
            item.image = NSImage(systemSymbolName: member.isAgent ? "sparkles" : "person.crop.circle",
                                 accessibilityDescription: nil)
            item.contentTintColor = i == selected ? .controlAccentColor : .secondaryLabelColor
            buttons.append(item)
            addSubview(item)
        }
        needsDisplay = true
    }

    @objc private func choose(_ sender: WorkspaceButton) {
        (superview as? OutlineEditor)?.rowRequests.pick(sender)
    }

    @objc private func reposition() {
        guard !isHidden, let editor = superview as? OutlineEditor, editor.canFollow else { return }
        guard var query = editor.presenceCaret(at: editor.selectedRange().location, affinity: editor.selectionAffinity),
              editor.visibleRect.intersects(query) else {
            editor.rowRequests.close()
            return
        }
        // Stay aligned with @ as the query grows. Follow the caret when the token wraps.
        if let trigger = editor.presenceCaret(at: start), query.minY <= trigger.midY, trigger.midY <= query.maxY {
            query = query.union(trigger)
        }
        guard let placement = RowRequestPlacement(viewport: editor.visibleRect, query: query, count: matches.count) else {
            editor.rowRequests.close()
            return
        }
        if limit != placement.rows {
            limit = placement.rows
            populate()
        }
        frame = placement.frame
        empty.frame = bounds.insetBy(dx: 10, dy: 9)
        let rowHeight = RowRequestPlacement.rowHeight
        for (slot, button) in buttons.enumerated() {
            button.frame = NSRect(x: 9, y: 4 + CGFloat(slot) * rowHeight, width: bounds.width - 18, height: rowHeight)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.stroke()
        if let current = buttons.first(where: { $0.tag == selected }) {
            NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: current.frame.insetBy(dx: -5, dy: 0), xRadius: 6, yRadius: 6).fill()
        }
    }
}
