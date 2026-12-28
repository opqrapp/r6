import AppKit

// The same attachment can appear in several paragraphs and panes. Keep layout local to each request.
final class ImageAttachment: NSTextAttachment {
    static let labelHeight: CGFloat = 24
    private static let heightLimit: CGFloat = 960

    private let source: NSSize
    private let render: (NSSize) -> NSImage
    let maximumWidth: Int
    let heightLimited: Bool

    init(source: NSSize, width: Int?, render: @escaping (NSSize) -> NSImage) {
        assert(source.width > 0 && source.height > 0)
        self.source = source
        self.render = render
        // Stop the handle where the pixels stop growing. Very tall captures still need a label.
        maximumWidth = Int(min(480, Self.heightLimit * source.width / source.height))
        let automatic = Int(min(190, 220 * source.width / source.height))
        let desired = max(48, min(width ?? automatic, 480))
        heightLimited = desired > maximumWidth
        super.init(data: nil, ofType: nil)
        bounds = frame(width: CGFloat(min(desired, max(48, maximumWidth))))
        image = render(bounds.size)
    }

    required init?(coder: NSCoder) { nil }

    func preview(width: Int) -> ImageAttachment {
        ImageAttachment(source: source, width: width, render: render)
    }

    private func frame(width: CGFloat) -> NSRect {
        let height = min(Self.heightLimit, width * source.height / source.width)
        assert(width > 0 && width <= 480 && height > 0)
        return NSRect(x: 0, y: -5, width: width, height: height + Self.labelHeight)
    }

    // Use the whole indented line, so a picture after text can wrap instead of shrinking to a sliver.
    fileprivate func availableWidth(in container: NSTextContainer, style: NSParagraphStyle?) -> CGFloat {
        let line = container.size.width - 2 * container.lineFragmentPadding
        let width = line - (style?.headIndent ?? 0) + min(0, style?.tailIndent ?? 0)
        return max(1, floor(width))
    }

    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: any NSTextLocation,
                                   textContainer: NSTextContainer?, proposedLineFragment: CGRect,
                                   position: CGPoint) -> CGRect {
        guard let textContainer else { return bounds }
        let available = availableWidth(in: textContainer, style: attributes[.paragraphStyle] as? NSParagraphStyle)
        return available < bounds.width ? frame(width: available) : bounds
    }

    override func image(for rect: CGRect, attributes: [NSAttributedString.Key: Any], location: any NSTextLocation,
                        textContainer: NSTextContainer?) -> NSImage? {
        if rect.size == bounds.size || rect.isEmpty { return image }
        // Repaint the label at its usual point size even in a very narrow pane.
        return render(rect.size)
    }
}

extension OutlineEditor {
    func imageAttachment(at index: Int) -> ImageAttachment? {
        guard let storage = textStorage, (0..<storage.length).contains(index) else { return nil }
        return storage.attribute(.attachment, at: index, effectiveRange: nil) as? ImageAttachment
    }

    func maximumImageWidth(at index: Int) -> Int {
        guard let attachment = imageAttachment(at: index), let container = textContainer else { return 0 }
        let style = textStorage?.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle
        let available = attachment.availableWidth(in: container, style: style)
        return Int(min(CGFloat(attachment.maximumWidth), available))
    }
}
