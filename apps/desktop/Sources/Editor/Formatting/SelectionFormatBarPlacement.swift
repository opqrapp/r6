import CoreGraphics

/// Size the bar around its visible controls. Hiding comments must not change
/// the five formatting targets or force the row label into compact mode.
struct SelectionFormatLayout {
    static let side: CGFloat = 32
    static let toolCount = 5
    static let inset: CGFloat = 2
    let compact: Bool
    let width: CGFloat
    let toggle: CGRect
    let leadingDivider: CGRect
    let trailingDivider: CGRect
    let comment: CGRect
    private let firstTool: CGRect

    init(available: CGFloat, canComment: Bool) {
        let padding: CGFloat = 4
        let rowLabel: CGFloat = 79
        let commentLabel: CGFloat = 61
        let separator: CGFloat = 11
        let regular = 2 * padding + rowLabel + separator + CGFloat(Self.toolCount) * Self.side
            + (canComment ? separator + commentLabel : 0)
        compact = available < regular
        let divider = compact ? 3 : separator
        let gap = (divider - 1) / 2
        let height = Self.side + 2 * padding
        toggle = CGRect(x: padding, y: padding, width: compact ? 42 : rowLabel, height: Self.side)
        leadingDivider = CGRect(x: toggle.maxX + gap, y: 0, width: 1, height: height)
        let start = toggle.maxX + divider
        let count = CGFloat(Self.toolCount)
        let room = available - start - padding - (canComment ? divider : 0)
        let side = compact ? min(Self.side, (room / (count + (canComment ? 1 : 0))).rounded(.down)) : Self.side
        let y = (height - side) / 2
        firstTool = CGRect(x: start, y: y, width: side, height: side)
        let end = start + count * side
        trailingDivider = CGRect(x: end + gap, y: 0, width: 1, height: height)
        comment = CGRect(x: end + divider, y: y, width: compact ? side : commentLabel, height: side)
        width = (canComment ? comment.maxX : end) + padding
    }

    func tool(at index: Int) -> CGRect {
        firstTool.offsetBy(dx: CGFloat(index) * firstTool.width, dy: 0)
    }
}

/// Coordinates are in the unflipped parent of the active editor pane.
struct SelectionFormatPlacement {
    static let height: CGFloat = 40
    static let menuHeight: CGFloat = 124
    let bar: CGRect
    let controls: SelectionFormatLayout
    let above: Bool
    private let area: CGRect

    init?(area: CGRect, target: CGRect, selection: CGRect, canComment: Bool, pinned: Self?) {
        let anchor = target.intersection(area)
        guard !anchor.isEmpty, area.width >= 180, area.height >= Self.height else { return nil }
        self.area = area
        let height = Self.height
        controls = SelectionFormatLayout(available: area.width - 12, canComment: canComment)
        let width = controls.width
        // A heading can make the vertical scroller appear while the menu is open.
        if let pinned, pinned.bar.width == width, area.insetBy(dx: 6, dy: 0).contains(pinned.bar) {
            bar = pinned.bar
            above = pinned.above
            return
        }
        let selected = selection.intersection(area).union(anchor)
        let rect = max(area.maxY - selected.maxY, selected.minY - area.minY) >= height + 4 ? selected : anchor
        let upper = area.maxY - rect.maxY
        let lower = rect.minY - area.minY
        // Choose a side before the first click, so opening the grid keeps
        // the row button under the pointer even near the top of the pane.
        let fullHeight = height + 8 + Self.menuHeight
        above = upper >= fullHeight + 8 || upper >= lower
        let gap = min(13, max(4, (above ? upper : lower) - fullHeight - 4))
        let left = max(area.minX + 6, min(area.maxX - width - 6, anchor.midX - width / 2))
        let bottom = above ? rect.maxY + gap : rect.minY - gap - height
        let y = min(area.maxY - height, max(area.minY, bottom.rounded()))
        bar = CGRect(x: left.rounded(), y: y, width: width, height: height)
    }

    // Keep the menu on the button's side of the selection even on short splits.
    // The list scrolls when the available height only fits part of the grid.
    func frames(extra requested: CGFloat, gap: CGFloat) -> (base: CGRect, extra: CGRect) {
        guard requested > 0 else { return (bar, .zero) }
        let gap = min(gap, area.height - bar.height)
        let height = min(requested, area.height - gap - bar.height)
        let space = above ? area.maxY - bar.maxY : bar.minY - area.minY
        let extra = min(height, max(min(40, height), space - gap - 4))
        let move = max(0, extra + gap - space)
        let base = bar.offsetBy(dx: 0, dy: above ? -move : move)
        let y = above ? base.maxY + gap : base.minY - gap - extra
        // A shorter bar still needs enough space for the three labeled columns.
        let width = requested == Self.menuHeight ? min(274, area.width - 12) : min(274, base.width)
        let x = min(base.minX, area.maxX - width - 6)
        return (base, CGRect(x: x, y: y, width: width, height: extra))
    }
}
