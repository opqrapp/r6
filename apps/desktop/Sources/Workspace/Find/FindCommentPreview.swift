import AppKit

/// Show the matching message beside its original passage without opening a thread or marking it read.
final class FindCommentPreview: NSView {
    private let icon = NSImageView()
    let passage = NSTextField(wrappingLabelWithString: "")
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        height.isActive = true
        isHidden = true
        icon.contentTintColor = .padoSecondary
        icon.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        passage.maximumNumberOfLines = 2
        passage.isSelectable = false
        passage.cell?.truncatesLastVisibleLine = true
        addSubview(icon)
        addSubview(passage)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ hit: FindHit, anchored: Bool) {
        guard case .comment = hit.item.id.target else { preconditionFailure() }
        let title = anchored ? FindTarget.comment.rawValue : "원문 위치가 없는 댓글"
        icon.image = NSImage(systemSymbolName: anchored ? "bubble.left" : "exclamationmark.bubble",
                             accessibilityDescription: title)
        passage.attributedStringValue = hit.snippet(leading: 8, limit: 220)
        passage.setAccessibilityLabel(title + " · " + hit.item.text)
        toolTip = hit.item.fullPath + " · " + title + " · " + hit.item.text
        height.constant = 54
        isHidden = false
        needsLayout = true
    }

    func hide() {
        guard !isHidden else { return }
        isHidden = true
        height.constant = 0
        passage.stringValue = ""
        passage.setAccessibilityLabel(nil)
        toolTip = nil
    }

    override func layout() {
        super.layout()
        icon.frame = NSRect(x: 14, y: floor(bounds.midY - 9), width: 18, height: 18)
        let width = max(0, bounds.width - 56)
        let box = NSRect(x: 0, y: 0, width: width, height: 44)
        let measured = min(44, ceil(passage.cell?.cellSize(forBounds: box).height ?? 18))
        passage.frame = NSRect(x: 42, y: floor(bounds.midY - measured / 2), width: width, height: measured)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.padoSidebar.setFill()
        dirtyRect.fill()
        NSColor.padoSeparator.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }
}
