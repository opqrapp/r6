import AppKit

/// Read the live tab without activating its editor. Also used for comments with no surviving anchor.
@MainActor
final class FindWindowExcerpt: NSView {
    private(set) weak var source: WorkspaceWindow?
    let tab: UUID
    private let heading = NSTextField.r6Label("")
    private let previous = NSTextField.r6Label("")
    private let passage = NSTextField(wrappingLabelWithString: "")
    private let next = NSTextField.r6Label("")

    init?(hit: FindHit, owner: WorkspaceWindow, source: WorkspaceWindow, tab: UUID) {
        guard source.window?.isExcludedFromWindowsMenu == false,
              source.paneLayout.group(for: tab) != nil, let content = source.panes.contents[tab],
              (content.space.remoteID ?? content.space.store.id) == hit.item.id.workspaceID,
              content.session.id == hit.item.id.documentID,
              let title = content.space.names[content.session.id] else { return nil }
        self.source = source
        self.tab = tab
        let body = owner.detail.body
        super.init(frame: body.bounds)
        switch hit.item.id.target {
        case .row, .attachment:
            let editor = content.editor
            guard owner !== source, let index = editor.matchingFindRow(hit),
                  let export = editor.workspace?.export else { return nil }
            let rows = editor.outline.rows
            if index > rows.startIndex, let before = try? export.row(rows[rows.index(before: index)]) {
                previous.stringValue = String(before.navigationTitle.suffix(96))
            }
            let after = rows.index(after: index)
            if after < rows.endIndex, let row = try? export.row(rows[after]) {
                next.stringValue = String(row.navigationTitle.prefix(96))
            }
        case .comment:
            guard let thread = try? content.space.sync.comments.matchingComment(hit) else { return nil }
            previous.stringValue = "“" + String(thread.anchor.quote.prefix(96)) + "”"
        }
        heading.stringValue = title + (owner === source ? " · 댓글 원문 위치 없음" : " · 다른 창 ↗")
        heading.toolTip = hit.item.path
        heading.lineBreakMode = .byTruncatingMiddle
        heading.font = .r6Font(ofSize: 14, weight: .semibold)
        previous.lineBreakMode = .byTruncatingHead
        next.lineBreakMode = .byTruncatingTail
        for label in [previous, next] { label.textColor = .secondaryLabelColor }
        passage.attributedStringValue = hit.snippet(leading: 24, limit: 240)
        passage.isSelectable = false
        passage.maximumNumberOfLines = 6
        passage.cell?.truncatesLastVisibleLine = true
        for label in [heading, previous, passage, next] { addSubview(label) }
        autoresizingMask = [.width, .height]
        body.addSubview(self)
    }

    required init?(coder: NSCoder) { nil }

    func remove() { removeFromSuperview() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        dirtyRect.fill()
    }

    override func layout() {
        super.layout()
        let width = min(640, max(0, bounds.width - 48))
        let x = floor((bounds.width - width) / 2)
        let box = NSRect(x: 0, y: 0, width: width, height: 140)
        let height = min(140, ceil(passage.cell?.cellSize(forBounds: box).height ?? 20) + 4)
        let y = max(12, floor((bounds.height - height - 100) / 2))
        heading.frame = NSRect(x: x, y: y, width: width, height: 22)
        previous.frame = NSRect(x: x, y: heading.frame.maxY + 18, width: width, height: 20)
        passage.frame = NSRect(x: x, y: previous.frame.maxY + 8, width: width, height: height)
        next.frame = NSRect(x: x, y: passage.frame.maxY + 8, width: width, height: 20)
    }
}
