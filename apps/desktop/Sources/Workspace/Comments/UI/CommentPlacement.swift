import AppKit

/// All rectangles are in the unflipped detail view. Leave the toolbar and a
/// little space for the shadow outside the usable area.
@MainActor
enum CommentPlacement {
    private static let gap: CGFloat = 9
    private static let margin: CGFloat = 8
    static let maximumHeight: CGFloat = 430
    private static let minimumConversation: CGFloat = 250

    static func width(in body: NSRect) -> CGFloat {
        max(0, min(CommentPanel.width, body.width - 2 * margin))
    }

    static func frame(in body: NSRect, target: NSRect, selection: NSRect, line: NSRect,
                      height: CGFloat, compactMinimum: CGFloat? = nil, promptRow: NSRect? = nil) -> NSRect {
        let area = body.insetBy(dx: margin, dy: margin)
        guard !area.isEmpty, !target.isEmpty, height > 0 else { return .zero }
        let width = Self.width(in: body)
        let preferred = min(height, maximumHeight, area.height)
        let minimum = min(preferred, minimumConversation)

        // Use the side only when neither vertical neighbor can contain the conversation.
        func beside(_ rect: NSRect) -> NSRect? {
            let right = ceil(rect.maxX + gap)
            let left = floor(rect.minX - gap - width)
            let x: CGFloat
            if right + width <= area.maxX { x = right }
            else if left >= area.minX { x = left }
            else { return nil }
            let top = min(area.maxY, round(target.midY + 18))
            return NSRect(x: x, y: max(area.minY, top - preferred), width: width, height: preferred)
        }
        // On narrow screens let long discussions scroll before covering the
        // quote. If it spans the viewport, protect the actual line first.
        let x = min(max(area.minX, round(target.minX)), area.maxX - width)
        func vertical(_ rect: NSRect, minimumHeight: CGFloat) -> NSRect? {
            let below = floor(rect.minY - gap - area.minY)
            let above = floor(area.maxY - rect.maxY - gap)
            guard max(below, above) >= minimumHeight else { return nil }
            if below >= preferred || below >= above {
                let size = min(below, preferred)
                return NSRect(x: x, y: area.minY + below - size, width: width, height: size)
            }
            return NSRect(x: x, y: area.maxY - above, width: width, height: min(above, preferred))
        }

        if let promptRow {
            // On a tall wrapped paragraph, protect all visible parts of the tag before falling back to the panel.
            guard let compactMinimum, width >= CommentPanel.minimumWidth, preferred >= compactMinimum else { return .zero }
            return vertical(promptRow.union(selection), minimumHeight: compactMinimum)
                ?? vertical(selection, minimumHeight: compactMinimum) ?? .zero
        }
        if let fit = vertical(selection, minimumHeight: minimum) ?? vertical(target, minimumHeight: minimum) {
            return fit
        }
        if let side = beside(selection.union(line)) ?? beside(selection) { return side }
        if let compactMinimum, let compact = vertical(target, minimumHeight: compactMinimum) { return compact }

        // A minimum-size window can be shorter than two composers. Put the
        // card against the far edge and keep the input and controls operable.
        let size = min(compactMinimum ?? minimum, minimum)
        // A short pane can leave just enough room if we give up the shadow margin.
        let below = target.midY >= area.midY
        var y = below ? area.minY : area.maxY - size
        if compactMinimum != nil {
            y = below ? max(body.minY, min(y, floor(target.minY - gap - size)))
                      : min(body.maxY - size, max(y, ceil(target.maxY + gap)))
        }
        return NSRect(x: x, y: y, width: width, height: size)
    }
}
