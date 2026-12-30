import AppKit

final class FindCell: NSTableCellView {
    static let key = NSUserInterfaceItemIdentifier("FindCell")
    private let icon = NSImageView()
    private let passage = NSTextField(labelWithString: "")
    private let path = NSTextField(labelWithString: "")
    private var fullPath = ""
    private var compactPath = ""
    private var fullWidth: CGFloat = 0
    private var compactWidth: CGFloat = 0
    private var excerpts: [(text: NSAttributedString, minimum: CGFloat)] = []
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        identifier = Self.key
        for label in [passage, path] {
            label.maximumNumberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        path.lineBreakMode = .byTruncatingMiddle
        path.alignment = .right
        path.font = .r6Font(ofSize: 11)
        path.textColor = .secondaryLabelColor
        icon.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        icon.contentTintColor = .secondaryLabelColor
        addSubview(icon)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ hit: FindHit, label: FindResultLabels.Label) {
        let symbol: String
        let type: String
        switch hit.item.id.target {
        case .title: (symbol, type) = ("doc.text", "문서 제목")
        case .row: (symbol, type) = ("text.alignleft", "본문")
        case .attachment: (symbol, type) = ("paperclip", "첨부")
        case .comment: (symbol, type) = ("bubble.left", FindTarget.comment.rawValue)
        }
        icon.image = hit.item.visibility == .draft ? PrivateTabIcon.image :
            NSImage(systemSymbolName: symbol, accessibilityDescription: type)
        fullPath = label.path
        compactPath = label.compact
        path.stringValue = compactPath
        compactWidth = ceil(path.intrinsicContentSize.width)
        path.stringValue = fullPath
        fullWidth = ceil(path.intrinsicContentSize.width)
        excerpts = hit.excerpts(ordinal: label.ordinal)
        let privacy = PrivateTabIcon.help(for: hit.item.visibility)
        toolTip = [type, privacy, label.ordinal, hit.item.text, hit.item.fullPath].compactMap { $0 }.joined(separator: " · ")
        setAccessibilityLabel(toolTip)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let size = FindLayout.icon
        let start = size + FindLayout.gap
        let width = max(0, bounds.width - start - FindLayout.gap)
        // A long occurrence number needs space before the match on a narrow sidebar.
        let room = width - (excerpts.last?.minimum ?? 0)
        let limit = floor(min(width * 0.40, max(width * 0.24, room)))
        let compact = fullWidth > limit
        let title = compact ? compactPath : fullPath
        if path.stringValue != title { path.stringValue = title }
        let labelWidth = min(limit, compact ? compactWidth : fullWidth)
        let available = width - labelWidth
        if let excerpt = excerpts.first(where: { $0.minimum <= available }) ?? excerpts.last,
           !passage.attributedStringValue.isEqual(to: excerpt.text) {
            passage.attributedStringValue = excerpt.text
        }
        icon.frame = NSRect(x: 0, y: floor(bounds.midY - size / 2), width: size, height: size)
        let height = ceil(passage.intrinsicContentSize.height)
        let top = floor((bounds.height - height) / 2)
        passage.frame = NSRect(x: start, y: top, width: available, height: height)
        let pathHeight = ceil(path.intrinsicContentSize.height)
        path.setFrameSize(NSSize(width: labelWidth, height: pathHeight))
        let baseline = top + passage.firstBaselineOffsetFromTop
        let pathTop = max(0, min(bounds.height - pathHeight, baseline - path.firstBaselineOffsetFromTop))
        path.setFrameOrigin(NSPoint(x: bounds.maxX - labelWidth, y: pathTop))
    }
}

extension FindHit {
    /// Reserve room for the first highlight and trailing context before adding a longer prefix.
    @MainActor
    fileprivate func excerpts(ordinal: String?) -> [(text: NSAttributedString, minimum: CGFloat)] {
        let prefix = NSMutableAttributedString()
        if let ordinal {
            prefix.append(NSAttributedString(string: ordinal + "  ", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor
            ]))
        }
        var excerpts: [(NSAttributedString, CGFloat)] = []
        for leading in [24, 10, 4, 0] {
            let text = NSMutableAttributedString(attributedString: prefix)
            text.append(snippet(leading: leading, limit: 180))
            if excerpts.last?.0.isEqual(to: text) == true { continue }
            var first = NSRange(location: 0, length: text.length)
            text.enumerateAttribute(.backgroundColor, in: first) { color, range, stop in
                if color != nil {
                    first = range
                    stop.pointee = true
                }
            }
            let throughMatch = text.attributedSubstring(from: NSRange(0..<first.upperBound)).size().width
            let minimum = min(text.size().width, throughMatch + 32)
            excerpts.append((text, ceil(minimum)))
        }
        return excerpts
    }

    /// Start near the first hit so a narrow sidebar cannot hide it behind a long prefix.
    @MainActor
    func snippet(leading: Int, limit: Int) -> NSAttributedString {
        assert(leading >= 0 && limit > leading)
        let text = item.text as NSString
        let first = ranges.first?.location ?? 0
        let start = max(0, first - leading)
        let length = min(limit, text.length - start)
        let section = text.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: length))
        let body = text.substring(with: section).components(separatedBy: .newlines).joined(separator: "↵")
        let prefix = section.location > 0 && leading > 0 ? "…" : ""
        let result = NSMutableAttributedString(string: prefix + body, attributes: [.font: NSFont.r6Font()])
        for range in ranges {
            let marked = NSIntersectionRange(range, section)
            guard marked.length > 0 else { continue }
            let local = NSRange(location: marked.location - section.location + prefix.utf16.count, length: marked.length)
            result.addAttributes([.backgroundColor: NSColor.systemYellow.withAlphaComponent(0.65),
                                  .foregroundColor: NSColor.black], range: local)
        }
        return result
    }
}
