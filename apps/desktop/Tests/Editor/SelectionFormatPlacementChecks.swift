import CoreGraphics

func checkSelectionFormatPlacement() {
    typealias Placement = SelectionFormatPlacement
    let pane = CGRect(x: 45, y: 10, width: 780, height: 620)
    let first = CGRect(x: 375, y: 360, width: 90, height: 24)
    let above = Placement(area: pane, target: first, selection: first,
                          canComment: true, recentCount: 0, pinned: nil)!
    let opened = above.frames(showLinkError: false)
    precondition(above.above && above.bar.width == 294 && opened.base == above.bar)
    precondition(opened.base.minY == first.maxY + 13 && opened.error == .zero)
    let invalid = above.frames(showLinkError: true)
    precondition(invalid.base == above.bar && invalid.error.minY == above.bar.maxY + 2)
    precondition(invalid.error.height == 24 && invalid.error.width == above.bar.width)
    let shortLink = above.frames(showLinkError: false, linkWidth: 140)
    precondition(shortLink.base.width == 380 && shortLink.base.midX == above.bar.midX)
    let longer = above.frames(showLinkError: true, linkWidth: 523.5)
    precondition(longer.base.width == 524 && longer.base.midX == above.bar.midX)
    precondition(longer.error.width == longer.base.width && longer.error.minX == longer.base.minX)
    let longest = above.frames(showLinkError: false, linkWidth: 2_048)
    precondition(longest.base.width == 760 && longest.base.minX == pane.minX + 6)
    precondition(above.frames(showLinkError: false).base == opened.base)
    let edge = first.offsetBy(dx: pane.maxX - first.maxX, dy: 0)
    let right = Placement(area: pane, target: edge, selection: edge,
                          canComment: false, recentCount: 0, pinned: nil)!
    precondition(right.frames(showLinkError: false, linkWidth: 540).base.maxX == pane.maxX - 6)
    var scrolled = pane
    scrolled.size.width -= 17
    let shifted = first.offsetBy(dx: 80, dy: -10)
    let pinned = Placement(area: scrolled, target: shifted, selection: shifted,
                           canComment: true, recentCount: 0, pinned: above)!
    precondition(pinned.bar == above.bar && pinned.above == above.above)
    let standalone = Placement(area: pane, target: first, selection: first,
                               canComment: false, recentCount: 0, pinned: above)!
    precondition(standalone.bar.width == 247 && standalone.bar.height == 44)
    precondition(standalone.controls.tool(at: 0) == above.controls.tool(at: 0))
    let updated = standalone.replacingRecents(count: 2)
    precondition(updated.bar.width == 319 && updated.bar.maxX == standalone.bar.maxX)
    precondition(popoverAnchor(updated) == popoverAnchor(standalone))
    precondition(updated.replacingRecents(count: 0).bar == standalone.bar)
    checkSelectionFormatButtons()
    checkRecentRowStyles()

    // A heading can wrap the selected words onto another line under the pointer.
    for margin: CGFloat in [0, 80, 160] {
        let top = CGRect(x: pane.minX, y: pane.maxY - margin - 24, width: 30, height: 24)
        let selection = top.union(top.offsetBy(dx: 100, dy: -42))
        let below = Placement(area: pane, target: top, selection: selection,
                              canComment: true, recentCount: 0, pinned: nil)!
        precondition(!below.above && below.bar.maxY == selection.minY - 13)
        let invalid = below.frames(showLinkError: true)
        precondition(invalid.base == below.bar && invalid.error.maxY + 2 == below.bar.minY)
        let expanded = below.replacingRecents(count: 2)
        precondition(expanded.bar.minX == pane.minX + 6 && expanded.bar.width == 366)
        precondition(popoverAnchor(expanded) == popoverAnchor(below))
        let moved = top.offsetBy(dx: 212, dy: -80)
        let pinned = Placement(area: pane, target: moved, selection: moved,
                               canComment: true, recentCount: 0, pinned: below)!
        precondition(pinned.bar == below.bar && !pinned.above)
    }

    let narrow = CGRect(x: 300, y: 50, width: 260, height: 150)
    for y: CGFloat in [50, 110, 174] {
        let anchor = CGRect(x: narrow.maxX - 40, y: y, width: 40, height: 24)
        let split = Placement(area: narrow, target: anchor, selection: anchor,
                              canComment: true, recentCount: 0, pinned: above)!
        precondition(narrow.contains(split.bar) && !anchor.intersects(split.bar))
        let invalid = split.frames(showLinkError: true)
        precondition(narrow.contains(invalid.base) && narrow.contains(invalid.error))
        precondition(!invalid.base.intersects(invalid.error) && invalid.error.height == 24)
        let clipped = split.frames(showLinkError: true, linkWidth: 600)
        precondition(clipped.base.minX == narrow.minX + 6 && clipped.base.maxX == narrow.maxX - 6)
        precondition(clipped.error.width == clipped.base.width && clipped.base.minY == invalid.base.minY)
    }
    for height: CGFloat in [44, 45, 56, 70] {
        let short = CGRect(x: 0, y: 0, width: 180, height: height)
        let split = Placement(area: short, target: short, selection: short,
                              canComment: false, recentCount: 2, pinned: nil)!
        let invalid = split.frames(showLinkError: true)
        precondition(short.contains(invalid.base.union(invalid.error)))
        precondition(invalid.error.height == max(0, height - 46))
    }
    precondition(Placement(area: narrow, target: first, selection: first,
                           canComment: true, recentCount: 0, pinned: above) == nil)
    print("선택 서식의 위아래 배치, 위치 고정과 좁은 분할 검사 통과")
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

private func checkSelectionFormatButtons() {
    for width in 180...400 {
        let pane = CGRect(x: 20, y: 10, width: width, height: 500)
        let target = CGRect(x: pane.maxX - 20, y: 260, width: 20, height: 24)
        for comments in [false, true] {
            for x in [pane.minX, pane.midX, pane.maxX - 20] {
                let anchor = CGRect(x: x, y: 260, width: 20, height: 24)
                checkOpenMenu(pane: pane, anchor: anchor, comments: comments)
            }
            for count in 0...2 {
                let placement = SelectionFormatPlacement(area: pane, target: target, selection: target,
                                                           canComment: comments, recentCount: count, pinned: nil)!
                precondition(pane.contains(placement.bar) && placement.bar.contains(popoverAnchor(placement)))
                let minimum = comments ? 266 : 231
                let capacity = [minimum + 32, minimum + 64].filter { width >= $0 }.count
                let layout = placement.controls
                precondition(layout.recents.count == min(count, capacity))
                checkButtonOrder(layout, comments: comments)
                if width >= minimum { precondition(layout.tool(at: 0).width >= 32) }
                if width >= 378 {
                    let inset = SelectionFormatLayout.inset
                    let fill = layout.tool(at: 0).insetBy(dx: inset, dy: inset)
                    precondition(fill.size == CGSize(width: 32, height: 32))
                }
            }
        }
    }
}

private func popoverAnchor(_ placement: SelectionFormatPlacement) -> CGRect {
    placement.controls.toggle.offsetBy(dx: placement.bar.minX, dy: placement.bar.minY)
}

private func checkOpenMenu(pane: CGRect, anchor: CGRect, comments: Bool) {
    typealias Placement = SelectionFormatPlacement
    var placement = Placement(area: pane, target: anchor, selection: anchor,
                              canComment: comments, recentCount: 0, pinned: nil)!
    let toggle = popoverAnchor(placement)
    for count in [1, 2, 2] {
        placement = placement.replacingRecents(count: count)
        precondition(pane.insetBy(dx: 6, dy: 0).contains(placement.bar))
        precondition(popoverAnchor(placement) == toggle)
        let moved = anchor.offsetBy(dx: 0, dy: 60)
        let pinned = Placement(area: pane, target: moved, selection: moved,
                               canComment: comments, recentCount: count, pinned: placement)!
        precondition(pinned.bar == placement.bar)
    }
}

private func checkButtonOrder(_ layout: SelectionFormatLayout, comments: Bool) {
    let icon = layout.tool(at: 0)
    precondition(icon.minX == 4 && icon.width == icon.height && icon.midY == 22)
    var right: CGFloat = 4
    for index in 0..<5 {
        let tool = layout.tool(at: index)
        precondition(tool.minX == right && tool.size == icon.size)
        right = tool.maxX
    }
    if comments {
        precondition(layout.leadingDivider.minX > right && layout.comment.minX > layout.leadingDivider.maxX)
        precondition(layout.comment.size == icon.size)
        right = layout.comment.maxX
    } else {
        precondition(layout.leadingDivider.isEmpty && layout.comment.isEmpty)
    }
    precondition(layout.trailingDivider.minX > right)
    right = layout.trailingDivider.maxX
    for recent in layout.recents {
        precondition(recent.minX >= right && recent.size == icon.size)
        right = recent.maxX
    }
    precondition(layout.toggle.minX >= right && layout.toggle.width == 48)
    precondition(layout.toggle.height == 36 && layout.toggle.midY == icon.midY)
    precondition(layout.toggle.maxX + 4 == layout.width)
}
