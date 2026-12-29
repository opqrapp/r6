import CoreGraphics

/// Inline tools, optional comment, recent row styles and the row menu.
struct SelectionFormatLayout {
    static let side: CGFloat = 36
    static let toolCount = 5
    static let inset: CGFloat = 2
    let width: CGFloat
    let maximumWidth: CGFloat
    let toggle: CGRect
    let leadingDivider: CGRect
    let trailingDivider: CGRect
    let comment: CGRect
    let recents: [CGRect]
    private let firstTool: CGRect

    init(available: CGFloat, canComment: Bool, recentCount: Int) {
        assert((0...2).contains(recentCount))
        let padding: CGFloat = 4
        let toggleWidth: CGFloat = 48
        let toolCount = CGFloat(Self.toolCount)
        let required = toolCount + (canComment ? 1 : 0)
        let separators: CGFloat = canComment ? 2 : 1
        let fixed = 2 * padding + toggleWidth
        let room = available - fixed
        let fullDivider: CGFloat = 11
        // Rounding can make a single shortcut slightly wider than two.
        let fullWidth = fixed + separators * fullDivider + (required + 2) * Self.side
        maximumWidth = min(available.rounded(.down), fullWidth)
        // Sacrifice older shortcuts before shrinking any target below 32 points.
        let minimum: CGFloat = 32
        let capacity = ((room - separators * 3) / minimum).rounded(.down) - required
        let visible = Int(max(0, min(CGFloat(recentCount), capacity)))
        let count = required + CGFloat(visible)
        let divider = min(fullDivider, max(3, ((room - count * minimum) / separators).rounded(.down)))
        let side = min(Self.side, ((room - separators * divider) / count).rounded(.down))
        let gap = ((divider - 1) / 2).rounded(.down)
        let height = SelectionFormatPlacement.height
        let y = (height - side) / 2
        firstTool = CGRect(x: padding, y: y, width: side, height: side)
        let end = padding + toolCount * side
        let dividerHeight: CGFloat = 22
        let dividerY = (height - dividerHeight) / 2
        leadingDivider = canComment ? CGRect(x: end + gap, y: dividerY, width: 1, height: dividerHeight) : .zero
        comment = canComment ? CGRect(x: end + divider, y: y, width: side, height: side) : .zero
        let group = canComment ? comment.maxX : end
        trailingDivider = CGRect(x: group + gap, y: dividerY, width: 1, height: dividerHeight)
        let start = group + divider
        recents = (0..<visible).map { index in
            CGRect(x: start + CGFloat(index) * side, y: y, width: side, height: side)
        }
        toggle = CGRect(x: start + CGFloat(visible) * side, y: padding, width: toggleWidth, height: Self.side)
        width = toggle.maxX + padding
        assert(width <= maximumWidth && side > 0)
    }

    func tool(at index: Int) -> CGRect {
        firstTool.offsetBy(dx: CGFloat(index) * firstTool.width, dy: 0)
    }
}

/// Coordinates are in the unflipped parent of the active editor pane.
struct SelectionFormatPlacement {
    static let height = SelectionFormatLayout.side + 8
    private(set) var bar: CGRect
    private(set) var controls: SelectionFormatLayout
    let above: Bool
    private let bounds: CGRect

    init?(area: CGRect, target: CGRect, selection: CGRect, canComment: Bool, recentCount: Int, pinned: Self?) {
        let anchor = target.intersection(area)
        guard !anchor.isEmpty, area.width >= 180, area.height >= Self.height else { return nil }
        bounds = area.insetBy(dx: 6, dy: 0)
        let height = Self.height
        controls = SelectionFormatLayout(available: bounds.width, canComment: canComment, recentCount: recentCount)
        let width = controls.width
        // Leave room on the left for shortcuts before the first menu click.
        let minimumRight = bounds.minX + controls.maximumWidth
        let maximumRight = bounds.maxX
        // A heading can make the vertical scroller appear while the menu is open.
        if let pinned, pinned.bar.minY >= area.minY, pinned.bar.maxY <= area.maxY {
            let right = min(maximumRight, max(minimumRight, pinned.bar.maxX))
            bar = CGRect(x: right - width, y: pinned.bar.minY, width: width, height: height)
            above = pinned.above
            return
        }
        let selected = selection.intersection(area).union(anchor)
        let rect = max(area.maxY - selected.maxY, selected.minY - area.minY) >= height + 4 ? selected : anchor
        let upper = area.maxY - rect.maxY
        let lower = rect.minY - area.minY
        // Prefer the toolbar above the selection, except near the top of the pane.
        above = upper >= lower || upper >= max(height + 4, area.height / 3)
        let gap = min(13, max(4, (above ? upper : lower) - height))
        let right = min(maximumRight, max(minimumRight, (anchor.midX + width / 2).rounded()))
        let bottom = above ? rect.maxY + gap : rect.minY - gap - height
        let y = min(area.maxY - height, max(area.minY, bottom.rounded()))
        bar = CGRect(x: right - width, y: y, width: width, height: height)
    }

    // Keep both the open menu and the toggle stationary while applying a style.
    func replacingRecents(count: Int) -> Self {
        var next = self
        next.controls = SelectionFormatLayout(available: bounds.width, canComment: !controls.comment.isEmpty,
                                              recentCount: count)
        next.bar.size.width = next.controls.width
        next.bar.origin.x = bar.maxX - next.bar.width
        return next
    }

    func frames(showLinkError: Bool, linkWidth: CGFloat? = nil) -> (base: CGRect, error: CGRect) {
        var base = bar
        if let linkWidth {
            let width = min(bounds.width, 760, max(380, linkWidth.rounded(.up)))
            let left = (bar.midX - width / 2).rounded()
            base.origin.x = min(bounds.maxX - width, max(bounds.minX, left))
            base.size.width = width
            assert(base.width >= bar.width && base.width <= bounds.width)
        }
        guard showLinkError else { return (base, .zero) }
        let gap = min(2, bounds.height - bar.height)
        let height = min(24, bounds.height - gap - bar.height)
        let space = above ? bounds.maxY - bar.maxY : bar.minY - bounds.minY
        let move = max(0, height + gap - space)
        base.origin.y += above ? -move : move
        let y = above ? base.maxY + gap : base.minY - gap - height
        return (base, CGRect(x: base.minX, y: y, width: base.width, height: height))
    }
}
