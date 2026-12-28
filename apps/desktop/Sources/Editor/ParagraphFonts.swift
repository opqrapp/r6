import AppKit

@MainActor
struct EditorFont: Equatable {
    static let sizes = 12...24
    static let defaultSize = 18

    static var families: [String] {
        NSFontManager.shared.availableFontFamilies.filter { !$0.isEmpty && !$0.hasPrefix(".") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    let family: String?
    let size: Int

    init(family: String? = nil, size: Int = defaultSize) {
        if let family, !family.hasPrefix("."), NSFontManager.shared.availableFontFamilies.contains(family) {
            self.family = family
        } else {
            self.family = nil
        }
        self.size = Self.sizes.contains(size) ? size : Self.defaultSize
    }

    init(stored: [String: Any]?) {
        self.init(family: stored?["family"] as? String, size: stored?["size"] as? Int ?? Self.defaultSize)
    }

    var stored: [String: Any] {
        var result: [String: Any] = ["size": size]
        if let family { result["family"] = family }
        return result
    }
}

// Share one immutable set across panes. An editor with marked text keeps its old set until commit.
@MainActor
final class ParagraphFonts {
    private static let defaultLineHeight: CGFloat = 24
    static let defaultGap: CGFloat = 6

    let setting: EditorFont
    let body: NSFont
    let paragraphGap: CGFloat
    private let bodyLineHeight: CGFloat
    private let styled: [RowStyle: NSFont]

    var bodyRowHeight: CGFloat { bodyLineHeight + paragraphGap }

    init(_ setting: EditorFont) {
        self.setting = setting
        let size = CGFloat(setting.size)
        let scale = size / CGFloat(EditorFont.defaultSize)
        bodyLineHeight = Self.defaultLineHeight * scale
        // Keep adjacent 22pt bullet and checkbox targets separate at the smallest size.
        paragraphGap = Self.defaultGap * max(1, scale)
        func heading(_ base: CGFloat, _ weight: NSFont.Weight) -> NSFont {
            .r6Font(ofSize: base * scale, weight: weight, family: setting.family)
        }
        body = .r6Font(ofSize: size, family: setting.family)
        styled = [
            .heading1: heading(32, .bold),
            .heading2: heading(28, .bold),
            .heading3: heading(25, .semibold),
            .heading4: heading(22, .semibold),
            .heading5: heading(20, .semibold),
            .heading6: heading(18, .semibold),
            .code: .monospacedSystemFont(ofSize: 16, weight: .regular)
        ]
        assert(bodyRowHeight >= 22)
    }

    func font(for style: RowStyle) -> NSFont { styled[style] ?? body }

    func minimumLineHeight(for style: RowStyle) -> CGFloat {
        style == .code ? Self.defaultLineHeight : bodyLineHeight
    }
}

extension OutlineEditor {
    @objc func refreshFonts() {
        guard paragraphFonts !== AppSettings.paragraphFonts, composition.depth == 0,
              composition.pending == nil, !hasMarkedText(), let storage = textStorage else { return }
        stopMotion()
        setHoveredRow(nil)
        let anchor = fontScrollAnchor()
        let previousSize = paragraphFonts.setting.size
        paragraphFonts = AppSettings.paragraphFonts

        // Update runs of equal styles without replacing text, attachments or selections.
        let textLength = storage.length
        var start = 0
        var current = font(for: lines[0].controls.style)
        func apply(until end: Int) {
            assert(start <= end && end <= textLength)
            if start < end {
                storage.addAttribute(.font, value: current, range: NSRange(location: start, length: end - start))
            }
            start = end
        }
        storage.beginEditing()
        if previousSize != paragraphFonts.setting.size { refreshParagraphHeights(in: storage) }
        for line in lines {
            let row = outline.rows[line.row]
            let next = font(for: row.style)
            if next !== current {
                apply(until: line.start)
                current = next
            }
            if row.needsInlineStyle {
                // Flush the base font first so it cannot overwrite bold and inline code.
                apply(until: line.start.advanced(by: row.text.utf16.count))
                decorateInline(row, in: storage, at: line.start)
            }
        }
        apply(until: textLength)
        storage.endEditing()
        // A trailing blank has no stored attributes, even when the caret is in another row.
        if let last = lines.last, last.start == storage.length {
            useTypingStyle(of: last)
        } else {
            useTypingStyle(of: lines[line(at: selectedRange().location)])
        }
        highlighting.refresh(in: self)
        commentHighlights.refresh(in: self)
        finishLayout(scrollToCaret: false)
        if let anchor, let rect = presenceCaret(at: anchor.position) {
            scroll(NSPoint(x: visibleRect.minX, y: max(0, rect.midY - anchor.offset)))
        }
        updateInsertionPointStateAndRestartTimer(false)
        selectionTools?.schedule()
        invalidatePeerOverlays()
    }

    // The caret can be far outside the viewport when the user is reading a long document.
    private func fontScrollAnchor() -> (position: Int, offset: CGFloat)? {
        guard enclosingScrollView != nil, !visibleRect.isEmpty, let manager = textLayoutManager,
              let viewport = manager.textViewportLayoutController.viewportRange else { return nil }
        let visible = visibleRect
        let selection = selectedRange().location
        if let point = manager.location(manager.documentRange.location, offsetBy: selection),
           viewport.contains(point), let rect = presenceCaret(at: selection), visible.intersects(rect) {
            return (selection, rect.midY - visible.minY)
        }
        guard visible.minY > 0 else { return nil }
        let position = characterIndexForInsertion(at: NSPoint(x: visible.minX, y: visible.minY + 1))
        guard let rect = presenceCaret(at: position) else { return nil }
        return (position, rect.midY - visible.minY)
    }
}
