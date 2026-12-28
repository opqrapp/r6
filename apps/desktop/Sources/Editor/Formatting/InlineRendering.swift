import AppKit

extension Row {
    var needsInlineStyle: Bool {
        style != .code && (!runs.isEmpty || DetectedWebLink.mayContainLink(text))
    }
}

extension OutlineEditor {
    func decorateInline(_ row: Row, in body: NSMutableAttributedString, at start: Int) {
        guard row.style != .code else { return }
        let base = font(for: row.style)
        let automatic = DetectedWebLink.detect(in: row.text, excluding: row.runs)
        var hasLinks = !automatic.isEmpty
        for run in row.runs {
            let marks = run.style.marks
            let bold = marks & InlineStyle.bold != 0
            var attrs: [NSAttributedString.Key: Any] = [:]
            if marks & InlineStyle.code != 0 {
                attrs[.font] = NSFont.monospacedSystemFont(ofSize: base.pointSize * 0.9, weight: bold ? .bold : .regular)
                attrs[.backgroundColor] = NSColor.secondaryLabelColor.withAlphaComponent(0.13)
            } else if bold {
                attrs[.font] = NSFont.r6Font(ofSize: base.pointSize, weight: .bold, family: paragraphFonts.setting.family)
            }
            // The Hangul fallback has no italic face.
            if marks & InlineStyle.italic != 0 { attrs[.obliqueness] = 0.21 }
            if marks & InlineStyle.strike != 0 { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let href = run.style.href {
                attrs[.webLink] = href
                hasLinks = true
            }
            body.addAttributes(attrs, range: NSRange(location: start.advanced(by: run.range.location),
                                                     length: run.range.length))
        }
        guard hasLinks else { return }
        for link in automatic {
            let range = NSRange(location: start.advanced(by: link.range.location), length: link.range.length)
            body.addAttribute(.webLink, value: link.href, range: range)
        }
        body.decorateWebLinks(in: NSRange(location: start, length: row.text.utf16.count))
    }

    // After TextKit commits input, repaint only the affected attributes. The text,
    // paragraph geometry and any attachment tokens still belong to TextKit.
    func refreshInlineStyle(at index: Int) {
        guard let storage = textStorage, let i = lines.index(ofRow: index) else { return }
        let row = outline.rows[index]
        guard row.style != .code else { return }
        let range = textRange(i...i)
        guard range.length > 0, NSMaxRange(range) <= storage.length else { return }
        storage.beginEditing()
        for key: NSAttributedString.Key in [.obliqueness, .underlineStyle, .backgroundColor, .toolTip,
                                            .webLink, .webLinkEnd, .kern] {
            storage.removeAttribute(key, range: range)
        }
        storage.addAttributes([.font: font(for: row.style),
                               .foregroundColor: row.style == .checked ? NSColor.secondaryLabelColor : NSColor.padoInk],
                              range: range)
        if row.style == .checked {
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        } else {
            storage.removeAttribute(.strikethroughStyle, range: range)
        }
        decorateInline(row, in: storage, at: range.location)
        storage.endEditing()
        useTypingStyle(of: lines[i])
    }

    func webLink(at point: NSPoint) -> URL? {
        guard canFollow, let storage = textStorage else { return nil }
        let index = characterIndexForInsertion(at: point)
        guard index != NSNotFound else { return nil }
        for i in [index, index.advanced(by: -1)] where (0..<storage.length).contains(i) {
            var range = NSRange()
            guard let href = storage.attribute(.webLink, at: i, effectiveRange: &range) as? String,
                  InlineStyle(href: href).isValid else { continue }
            var hit = false
            enumerateCommentRects(for: range) { rect in
                hit = rect.contains(point)
                return !hit
            }
            if hit { return URL(string: href) }
        }
        return nil
    }
}
