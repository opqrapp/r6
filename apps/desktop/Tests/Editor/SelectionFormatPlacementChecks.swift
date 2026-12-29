import CoreGraphics

func checkSelectionFormatPlacement() {
    checkRecentRowStyles()
    typealias Placement = SelectionFormatPlacement
    let pane = CGRect(x: 45, y: 10, width: 780, height: 620)
    let first = CGRect(x: 375, y: 360, width: 90, height: 24)
    let above = Placement(area: pane, target: first, selection: first, canComment: true, pinned: nil)!
    let opened = above.frames(extra: Placement.menuHeight, gap: 8)
    precondition(above.above && above.bar.width == 330 && opened.base == above.bar)
    precondition(opened.base.minY == first.maxY + 13 && opened.extra.minY == opened.base.maxY + 8)
    precondition(opened.extra.width == 274 && opened.extra.height == 124)
    var scrolled = pane
    scrolled.size.width -= 17
    let shifted = first.offsetBy(dx: 80, dy: -10)
    let pinned = Placement(area: scrolled, target: shifted, selection: shifted, canComment: true, pinned: above)!
    precondition(pinned.bar == above.bar && pinned.frames(extra: Placement.menuHeight, gap: 8).extra == opened.extra)
    let standalone = Placement(area: pane, target: first, selection: first, canComment: false, pinned: above)!
    precondition(standalone.bar.width == 258 && !standalone.controls.compact)
    precondition(standalone.controls.toggle == above.controls.toggle)
    precondition(standalone.frames(extra: Placement.menuHeight, gap: 8).extra.width == 274)
    checkSelectionFormatButtons()

    // A heading can wrap the selected words onto another line under the pointer.
    for margin: CGFloat in [0, 80, 160] {
        let top = CGRect(x: pane.minX, y: pane.maxY - margin - 24, width: 30, height: 24)
        let selection = top.union(top.offsetBy(dx: 100, dy: -42))
        let below = Placement(area: pane, target: top, selection: selection, canComment: true, pinned: nil)!
        let grid = below.frames(extra: Placement.menuHeight, gap: 8)
        precondition(!below.above && grid.base == below.bar && grid.base.maxY < selection.minY)
        precondition(grid.extra.maxY + 8 == grid.base.minY && grid.extra.height == 124)
        let moved = top.offsetBy(dx: 212, dy: -80)
        let pinned = Placement(area: pane, target: moved, selection: moved, canComment: true, pinned: below)!
        precondition(pinned.bar == grid.base && pinned.frames(extra: Placement.menuHeight, gap: 8).extra == grid.extra)
    }

    let narrow = CGRect(x: 300, y: 50, width: 260, height: 150)
    for y: CGFloat in [50, 110, 174] {
        let anchor = CGRect(x: narrow.maxX - 40, y: y, width: 40, height: 24)
        let split = Placement(area: narrow, target: anchor, selection: anchor, canComment: true, pinned: above)!
        let grid = split.frames(extra: Placement.menuHeight, gap: 8)
        precondition(narrow.contains(grid.base) && narrow.contains(grid.extra))
        precondition(grid.base.width == 248 && grid.extra.width == 248 && !grid.base.intersects(grid.extra))
        precondition(grid.extra.height >= 32 && grid.extra.height < Placement.menuHeight)
    }
    precondition(Placement(area: narrow, target: first, selection: first, canComment: true, pinned: above) == nil)
    print("선택 서식의 위아래 배치, 위치 고정과 좁은 분할 검사 통과")
}

private func checkSelectionFormatButtons() {
    for width in 180...360 {
        let pane = CGRect(x: 20, y: 10, width: width, height: 500)
        let target = CGRect(x: pane.maxX - 20, y: 260, width: 20, height: 24)
        for comments in [false, true] {
            let placement = SelectionFormatPlacement(area: pane, target: target, selection: target,
                                                       canComment: comments, pinned: nil)!
            let layout = placement.controls
            let menu = placement.frames(extra: SelectionFormatPlacement.menuHeight, gap: 8)
            precondition(pane.contains(menu.base) && pane.contains(menu.extra))
            let arrow = menu.base.minX + layout.toggle.midX
            precondition(arrow >= menu.extra.minX + 7 && arrow <= menu.extra.maxX - 7)
            var right = layout.leadingDivider.maxX
            for i in 0..<5 {
                let icon = layout.tool(at: i)
                precondition(icon.minX >= right && icon.width == icon.height && icon.midY == 20)
                if width >= 260 {
                    let inset = SelectionFormatLayout.inset
                    let fill = icon.insetBy(dx: inset, dy: inset)
                    precondition(icon.width == 32 && fill.width == 28 && fill.height == 28)
                }
                right = icon.maxX
            }
            if comments {
                precondition(layout.trailingDivider.minX > right && layout.comment.minX > layout.trailingDivider.maxX)
                if layout.compact { precondition(layout.comment.width == layout.comment.height) }
                right = layout.comment.maxX
            }
            precondition(right + 4 == menu.base.width)
        }
    }
}

private func checkRecentRowStyles() {
    var history = RecentRowStyles()
    precondition(history.record(.quote, fromMenu: true))
    precondition(!history.record(.quote, fromMenu: true))
    precondition(history.record(.heading2, fromMenu: true))
    precondition(history.displayed == [.heading2, .quote])
    precondition(history.record(.normal, fromMenu: true))
    precondition(history.displayed == [.normal, .heading2])
    // Shortcut clicks defer movement. A subsequent menu choice can reveal that order.
    precondition(!history.record(.heading2, fromMenu: false))
    precondition(history.displayed == [.normal, .heading2])
    precondition(history.record(.heading2, fromMenu: true))
    precondition(history.displayed == [.heading2, .normal])
    precondition(!history.record(.normal, fromMenu: false))
    history.refresh()
    precondition(history.displayed == [.normal, .heading2])
}
