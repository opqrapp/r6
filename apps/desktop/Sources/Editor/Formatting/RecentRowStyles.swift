/// Menu choices appear immediately. Shortcut clicks keep their targets until the next selection.
struct RecentRowStyles {
    private var latest: [RowStyle] = []
    private(set) var displayed: [RowStyle] = []

    /// Returns true only when the visible order changes during this selection.
    mutating func record(_ style: RowStyle, fromMenu: Bool) -> Bool {
        if latest.first != style {
            latest = [style] + latest.prefix(1)
        }
        assert(latest.count <= 2 && Set(latest).count == latest.count)
        guard fromMenu, displayed != latest else { return false }
        refresh()
        return true
    }

    mutating func refresh() {
        displayed = latest
    }
}
