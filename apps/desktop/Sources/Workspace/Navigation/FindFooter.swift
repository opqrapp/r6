import AppKit

final class FindFooter: NSView {
    weak var find: FindPanel?
    let height = FindLayout.button + 2 * FindLayout.gap
    let count = NSTextField(labelWithString: "")
    let path = ExplorerHeader.makeButton()
    let previous = ExplorerHeader.makeButton()
    let next = ExplorerHeader.makeButton()
    private var countWidth: CGFloat = 0
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        count.textColor = .secondaryLabelColor
        count.maximumNumberOfLines = 1
        count.lineBreakMode = .byTruncatingHead
        addSubview(count)
        path.font = .r6Font(ofSize: 11)
        path.alignment = .left
        path.imagePosition = .noImage
        path.cell?.lineBreakMode = .byTruncatingMiddle
        path.target = self
        path.action = #selector(open)
        addSubview(path)
        for button in [previous, next] {
            let symbol = button === previous ? "chevron.up" : "chevron.down"
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.toolTip = button === previous ? "이전 결과" : "다음 결과"
            button.setAccessibilityLabel(button.toolTip)
            button.target = self
            button.action = #selector(move)
            addSubview(button)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.padoSeparator.setFill()
        let row = FindLayout.row(width: bounds.width, top: 0)
        NSRect(x: row.minX, y: 0, width: row.width, height: 1).fill()
    }

    override func layout() {
        super.layout()
        let row = FindLayout.row(width: bounds.width, top: FindLayout.gap)
        let columns = FindLayout.split(row)
        previous.frame = columns.first
        next.frame = columns.second
        let height = min(row.height, 2 * ceil(count.intrinsicContentSize.height / 2))
        count.frame = NSRect(x: row.minX, y: row.midY - height / 2, width: min(countWidth, columns.content.width),
                             height: height)
        let left = count.frame.maxX + FindLayout.gap
        path.frame = NSRect(x: left, y: row.minY, width: max(0, columns.content.maxX - left), height: row.height)
    }

    func render(hasQuery: Bool, position: Int, total: Int, more: Bool, selected: FindHit?, lost: Bool) {
        assert((0...total).contains(position))
        isHidden = !hasQuery
        count.isHidden = !hasQuery
        let ordinal = lost && total > 0 ? "–" : String(position)
        let amount = String(total) + (more ? "+" : "")
        count.stringValue = "\(ordinal)/\(amount)"
        // Reserve the widest ordinal so the path stays put when moving from 9 to 10.
        let attributes: [NSAttributedString.Key: Any] = [.font: count.font ?? NSFont.r6Font(ofSize: 11)]
        let extra = String(total).size(withAttributes: attributes).width - ordinal.size(withAttributes: attributes).width
        countWidth = ceil(count.intrinsicContentSize.width + max(0, extra))
        count.toolTip = count.stringValue
        count.setAccessibilityLabel("검색 결과 \(count.stringValue)")
        path.title = selected?.item.displayPath ?? ""
        path.image = selected?.item.isPrivateTab == true ? PrivateTabIcon.image : nil
        path.imagePosition = path.image == nil ? .noImage : .imageLeading
        path.toolTip = selected.map { $0.item.displayPath + " 열기" }
        path.setAccessibilityLabel(path.toolTip)
        path.isHidden = selected == nil
        previous.isEnabled = position > 1
        next.isEnabled = position < total || more
        needsLayout = true
    }

    @objc private func move(_ sender: NSButton) { find?.step(sender === previous ? -1 : 1) }

    @objc private func open() {
        guard !path.isHidden else { return }
        find?.activate()
    }
}
