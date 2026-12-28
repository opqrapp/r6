import AppKit

@MainActor
func checkImageAttachmentLayout() {
    let auto = ImageAttachment(source: NSSize(width: 4, height: 3), width: nil, render: NSImage.init(size:))
    let manual = auto.preview(width: 320)
    precondition(auto !== manual && auto.bounds.width == 190)
    precondition(manual.bounds.size == NSSize(width: 320, height: 240 + ImageAttachment.labelHeight))
    precondition(manual.preview(width: Int.min).bounds.width == 48)
    precondition(manual.preview(width: Int.max).bounds.width == 480)

    let portrait = ImageAttachment(source: NSSize(width: 1, height: 4), width: nil, render: NSImage.init(size:))
    precondition(portrait.bounds.width == 55 && portrait.maximumWidth == 240)
    let tall = portrait.preview(width: 480)
    precondition(tall.heightLimited && tall.bounds.size == NSSize(width: 240, height: 984))
    let strip = ImageAttachment(source: NSSize(width: 1, height: 40), width: nil, render: NSImage.init(size:))
    precondition(strip.maximumWidth < 48 && strip.bounds.size == NSSize(width: 48, height: 984))

    // The same cached object may be displayed in split panes or next to another image.
    let location = NSTextContentStorage().documentRange.location
    let style = NSMutableParagraphStyle()
    style.headIndent = 24
    let container = NSTextContainer(size: NSSize(width: 296, height: 600))
    container.lineFragmentPadding = 31
    func measure() -> NSRect {
        manual.attachmentBounds(for: [.paragraphStyle: style], location: location, textContainer: container,
                                proposedLineFragment: NSRect(origin: .zero, size: container.size),
                                position: NSPoint(x: 200, y: 0))
    }
    let narrow = measure()
    precondition(narrow.size == NSSize(width: 210, height: 157.5 + ImageAttachment.labelHeight))
    let card = manual.image(for: narrow, attributes: [:], location: location, textContainer: container)
    precondition(card?.size == narrow.size && manual.image?.size == manual.bounds.size)
    style.tailIndent = -14
    precondition(measure().width == 196)
    container.size.width = 600
    precondition(measure().width == 320 && manual.bounds.width == 320 && auto.bounds.width == 190)
}
