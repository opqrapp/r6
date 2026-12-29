import AppKit

extension NSAttributedString.Key {
    static let webLink = Self("com.opqrapp.r6.web-link")
    static let webLinkEnd = Self("com.opqrapp.r6.web-link-end")
}

extension NSMutableAttributedString {
    @MainActor
    func decorateWebLinks(in paragraph: NSRange, preview: NSRange? = nil) {
        func decorate(_ range: NSRange) {
            addAttribute(.foregroundColor, value: NSColor.linkColor, range: range)
            let last = NSMaxRange(range).advanced(by: -1)
            let glyph = mutableString.rangeOfComposedCharacterSequence(at: last)
            guard glyph.location >= range.location, NSMaxRange(glyph) == NSMaxRange(range),
                  let font = attribute(.font, at: last, effectiveRange: nil) as? NSFont else { return }
            // At the paragraph end the button fits in the padding, leaving the caret before it.
            if NSMaxRange(range) < NSMaxRange(paragraph) {
                let text = mutableString.substring(with: glyph) as NSString
                let advance = text.size(withAttributes: [.font: font]).width
                addAttribute(.webLinkEnd, value: advance, range: glyph)
                addAttribute(.kern, value: WebLinkButton.width(for: font), range: glyph)
            } else {
                addAttribute(.webLinkEnd, value: CGFloat.zero, range: glyph)
            }
        }
        // Enumerating just the destination joins adjacent runs with different font styles.
        enumerateAttribute(.webLink, in: paragraph) { value, range, _ in
            guard let href = value as? String else { return }
            addAttribute(.toolTip, value: "↗ 또는 ⌘클릭으로 열기  " + href, range: range)
            decorate(range)
        }
        if let preview { decorate(preview) }
    }
}

struct WebLinkButton {
    let frame: NSRect
    let href: String?
    fileprivate let glyphOffset: Int

    static func width(for font: NSFont) -> CGFloat {
        min(30, max(16, (font.pointSize * 0.9).rounded() + 5))
    }

    @MainActor
    func draw() {
        let box = frame.insetBy(dx: 2.5, dy: 2.5)
        let border = NSBezierPath(roundedRect: box, xRadius: 2, yRadius: 2)
        border.lineWidth = 1.5
        NSColor.linkColor.withAlphaComponent(href == nil ? 0.3 : 0.55).setStroke()
        border.stroke()
        let inset = box.width * 0.29
        let arrow = box.insetBy(dx: inset, dy: inset)
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.lineWidth = 1.5
        path.move(to: CGPoint(x: arrow.minX, y: arrow.maxY))
        path.line(to: CGPoint(x: arrow.maxX, y: arrow.minY))
        path.move(to: CGPoint(x: arrow.minX, y: arrow.minY))
        path.line(to: CGPoint(x: arrow.maxX, y: arrow.minY))
        path.line(to: CGPoint(x: arrow.maxX, y: arrow.maxY))
        NSColor.linkColor.withAlphaComponent(href == nil ? 0.55 : 1).setStroke()
        path.stroke()
    }
}

extension NSTextLineFragment {
    // Drawing and hit testing use the same wrapped line and origin, including during row motion.
    @MainActor
    func enumerateWebLinkButtons(at origin: CGPoint, _ visit: (WebLinkButton) -> Void) {
        guard characterRange.length > 0 else { return }
        let source = attributedString
        let bounds = typographicBounds.offsetBy(dx: origin.x, dy: origin.y)
        source.enumerateAttributes(in: characterRange) { attributes, range, _ in
            guard let advance = attributes[.webLinkEnd] as? CGFloat, let font = attributes[.font] as? NSFont else { return }
            let href = attributes[.webLink] as? String
            let width = WebLinkButton.width(for: font)
            let x = advance == 0 ? bounds.maxX : bounds.minX + locationForCharacter(at: range.location).x + advance
            let center = glyphOrigin.y > 0 ? bounds.minY + glyphOrigin.y - font.capHeight / 2 : bounds.midY
            let frame = NSRect(x: x, y: center - width / 2, width: width, height: width)
            visit(WebLinkButton(frame: frame, href: href, glyphOffset: range.location))
        }
    }
}

extension OutlineEditor {
    func webLinkButton(at point: NSPoint, in current: NSTextLayoutFragment? = nil) -> WebLinkButton? {
        guard canFollow, let button = buttonGeometry(at: point, in: current)?.button,
              button.href != nil else { return nil }
        return button
    }

    // The caret nearest the arrow can belong to the next link. Use its drawing glyph instead.
    func webLinkButtonIndex(at point: NSPoint) -> Int? {
        guard canFollow, let manager = textLayoutManager,
              let (button, fragment) = buttonGeometry(at: point, in: nil), button.href != nil else { return nil }
        let start = manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)
        let (index, overflow) = start.addingReportingOverflow(button.glyphOffset)
        return overflow ? nil : index
    }

    // TextKit places the insertion point halfway through the kern or at its end.
    // Probe inside the button in both cases, without crossing a soft wrap.
    func webLinkCaret(_ rect: NSRect, at position: Int) -> NSRect {
        guard let storage = textStorage, position > 0, position <= storage.length,
              let width = storage.attribute(.kern, at: position.advanced(by: -1), effectiveRange: nil) as? CGFloat,
              width > 0, composition.pending == nil, !hasMarkedText() else { return rect }
        let point = NSPoint(x: rect.minX - width / 4, y: rect.midY)
        guard let button = buttonGeometry(at: point, in: nil)?.button,
              rect.minX <= button.frame.maxX + 2 else { return rect }
        return rect.offsetBy(dx: button.frame.minX - rect.minX, dy: 0)
    }

    private func buttonGeometry(at point: NSPoint, in current: NSTextLayoutFragment?)
        -> (button: WebLinkButton, fragment: NSTextLayoutFragment)? {
        guard let manager = textLayoutManager else { return nil }
        let inset = textContainerOrigin
        // The button can extend past the fragment into the right padding.
        let hit = CGPoint(x: min(point.x, textRight - 1) - inset.x, y: point.y - inset.y)
        guard let fragment = current ?? manager.textLayoutFragment(for: hit) else { return nil }
        let frame = fragment.layoutFragmentFrame
        guard let line = fragment.textLineFragment(forVerticalOffset: hit.y - frame.minY,
                                                    requiresExactMatch: true) else { return nil }
        var result: WebLinkButton?
        line.enumerateWebLinkButtons(at: CGPoint(x: frame.minX + inset.x, y: frame.minY + inset.y)) { button in
            if button.frame.contains(point) { result = button }
        }
        return result.map { ($0, fragment) }
    }
}
