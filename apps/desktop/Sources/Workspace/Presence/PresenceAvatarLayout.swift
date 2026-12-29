import Foundation

/// Keep the menu and +N at the right edge. Only the faces borrow path space on hover.
struct PresenceAvatarLayout: Equatable {
    static let capacity = 8
    static let compactWidth: CGFloat = 45
    private static let step: CGFloat = 18

    let width: CGFloat
    let compressed: Bool
    let visible: Int
    let overflow: Int

    init(count: Int, following: Bool, width row: CGFloat, reserve: CGFloat, expanded: Bool) {
        assert(count >= 0 && row >= 0 && reserve >= 0)
        let available = row - reserve
        compressed = count > 1 && !following && row < 105
        guard count > 0, !following else {
            width = count == 0 ? 26 : (available < 112 ? Self.compactWidth : min(156, available))
            visible = count == 0 ? 0 : 1
            overflow = 0
            return
        }
        let extra = min(3, max(1, (available - Self.compactWidth) / Self.step))
        let slots = min(count, 1 + Int(extra))
        let collapsed = count > slots ? slots - 1 : slots
        overflow = count - collapsed
        if expanded && overflow > 0 {
            let room = max(1, min(CGFloat(Self.capacity), (row - 39) / 16))
            visible = min(count, max(collapsed, Int(room)))
            width = min(row, Self.compactWidth + Self.step * CGFloat(visible))
        } else {
            visible = collapsed
            // Keep the parent link and current title clickable even in a 260 pt split.
            let preferred = Self.compactWidth + Self.step * CGFloat(slots - 1)
            width = min(preferred, max(Self.compactWidth, row - 52))
        }
        assert(visible > 0 && visible <= Self.capacity && visible <= count)
    }
}
