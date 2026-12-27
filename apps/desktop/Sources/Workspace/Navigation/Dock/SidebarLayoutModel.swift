import Foundation

enum SidebarSide: String, CaseIterable, Codable { case left, right }
typealias SidebarMode = NavigationSidebar.Mode

enum SidebarPlacement: Equatable {
    case full(SidebarSide)
    case split(SidebarMode, above: Bool)
    // The insertion index counts icons after removing the source.
    case icons(SidebarSide, index: Int)
}

/// Each tool has one icon on one side. Only explicitly split tools belong to
/// groups. Activating any member selects that whole group on its side.
struct SidebarLayoutModel: Equatable, Codable {
    private var left = SidebarStack()
    private var right = SidebarStack(icons: SidebarMode.allCases, active: .pins)

    init() {}

    private subscript(_ side: SidebarSide) -> SidebarStack {
        get { side == .left ? left : right }
        set {
            if side == .left { left = newValue }
            else { right = newValue }
        }
    }

    var isValid: Bool {
        let icons = left.icons + right.icons
        return icons.count == SidebarMode.allCases.count && Set(icons).count == icons.count
            && left.isValid && right.isValid
    }

    // The status bar keeps its own order, independent of the vertical panel layout.
    func icons(_ side: SidebarSide) -> [SidebarMode] { self[side].icons }
    func side(of mode: SidebarMode) -> SidebarSide { left.icons.contains(mode) ? .left : .right }
    func visible(_ side: SidebarSide) -> [SidebarMode] { self[side].shown.map(\.mode) }
    func preferred(_ side: SidebarSide) -> SidebarMode? { self[side].active }
    func weights(_ side: SidebarSide) -> [CGFloat] { self[side].shown.map(\.weight) }
    func canRestore(_ side: SidebarSide) -> Bool { self[side].previous != nil }

    mutating func resize(_ side: SidebarSide, weights: [CGFloat]) {
        self[side].resize(weights)
        assert(isValid)
    }

    mutating func show(_ mode: SidebarMode) {
        self[side(of: mode)].select(mode)
        assert(isValid)
    }

    mutating func hide(_ mode: SidebarMode) {
        let side = side(of: mode)
        guard visible(side).contains(mode) else { return }
        self[side].select(nil)
        assert(isValid)
    }

    mutating func focus(_ mode: SidebarMode) {
        if visible(side(of: mode)).contains(mode) { show(mode) }
    }

    mutating func restore(_ side: SidebarSide) {
        self[side].restore()
        assert(isValid)
    }

    // Closing a temporary panel must keep any divider edits made while it was open.
    mutating func restore(_ side: SidebarSide, from previous: Self) {
        guard icons(side) == previous.icons(side) else { return }
        self[side].restoreSelection(from: previous[side])
        assert(isValid)
    }

    mutating func move(_ mode: SidebarMode, to placement: SidebarPlacement, reveal: Bool? = nil) {
        let source = side(of: mode)
        switch placement {
        case let .icons(side, index):
            var icons = icons(side).filter { $0 != mode }
            guard (0...icons.count).contains(index) else { return }
            icons.insert(mode, at: index)
            if side != source {
                let open = reveal ?? visible(source).contains(mode)
                self[source].remove(mode)
                if open { self[side].select(mode) }
            }
            self[side].icons = icons
        case let .full(side):
            if source != side {
                self[source].remove(mode)
                self[side].icons.append(mode)
            }
            self[side].maximize(mode)
        case let .split(target, above):
            let side = side(of: target)
            guard mode != target, visible(side).contains(target) else { return }
            if source != side {
                self[source].remove(mode)
                self[side].icons.append(mode)
            }
            self[side].split(target, adding: mode, above: above)
        }
        assert(isValid)
    }
}

private struct SidebarPart: Equatable, Codable {
    let mode: SidebarMode
    var weight: CGFloat = 1
}

private struct SidebarStack: Equatable, Codable {
    struct Previous: Equatable, Codable {
        let parts: [SidebarPart]
        let focused: SidebarMode
    }

    var icons: [SidebarMode] = []
    var active: SidebarMode?
    private var groups: [[SidebarPart]] = []
    private(set) var previous: Previous?

    init(icons: [SidebarMode] = [], active: SidebarMode? = nil) {
        self.icons = icons
        self.active = active
    }

    private func index(of mode: SidebarMode) -> Int? {
        groups.firstIndex { group in group.contains { $0.mode == mode } }
    }

    private func parts(for mode: SidebarMode) -> [SidebarPart] {
        if let index = index(of: mode) { return groups[index] }
        return [SidebarPart(mode: mode)]
    }

    var shown: [SidebarPart] { active.map(parts(for:)) ?? [] }

    var isValid: Bool {
        if let active, !icons.contains(active) { return false }
        func valid(_ parts: [SidebarPart]) -> Bool {
            parts.count > 1 && parts.allSatisfy { $0.weight.isFinite && $0.weight > 0 }
                && abs(parts.reduce(CGFloat.zero) { $0 + $1.weight } - 1) < 1e-9
        }
        var remaining = Set(icons)
        for group in groups {
            guard valid(group) else { return false }
            for part in group {
                guard remaining.remove(part.mode) != nil else { return false }
            }
        }
        guard let previous else { return true }
        guard let active, remaining.contains(active), valid(previous.parts) else { return false }
        let modes = previous.parts.map(\.mode)
        let others = modes.filter { $0 != active }
        guard let first = others.first, Set(modes).count == modes.count, Set(modes).isSubset(of: icons),
              modes.contains(previous.focused) else { return false }
        return parts(for: first).map(\.mode) == others
    }

    mutating func select(_ mode: SidebarMode?) {
        if active != mode { previous = nil }
        active = mode
    }

    mutating func restoreSelection(from saved: Self) {
        active = saved.active
        previous = saved.previous
        // A different group may have been resized without invalidating this split.
        if previous != nil && !isValid { previous = nil }
    }

    mutating func resize(_ weights: [CGFloat]) {
        guard let active, let i = index(of: active), groups[i].count == weights.count else { return }
        let sum = weights.reduce(0, +)
        guard sum.isFinite, weights.allSatisfy({ $0 > 0 }) else { return }
        let shares = weights.map { $0 / sum }
        guard shares.allSatisfy({ $0 > 0 }) else { return }
        for j in groups[i].indices { groups[i][j].weight = shares[j] }
    }

    mutating func maximize(_ mode: SidebarMode) {
        guard active != mode || index(of: mode) != nil else { return }
        let wasGrouped = index(of: mode) != nil
        let before = wasGrouped ? parts(for: mode) : shown
        let focus = before.first(where: { $0.mode == active })?.mode ?? mode
        detach(mode)
        select(mode)
        if before.count > 1 { previous = Previous(parts: before, focused: focus) }
    }

    mutating func restore() {
        guard let previous, let other = previous.parts.first(where: { $0.mode != active }) else { return }
        if let i = index(of: other.mode) { groups[i] = previous.parts }
        else { groups.append(previous.parts) }
        active = previous.focused
        self.previous = nil
    }

    mutating func remove(_ mode: SidebarMode) {
        detach(mode)
        icons.removeAll { $0 == mode }
    }

    // Detach one tool. Its companions keep their order and relative heights.
    private mutating func detach(_ mode: SidebarMode) {
        let detachedActive = active == mode
        if let i = index(of: mode) {
            var rest = groups.remove(at: i).filter { $0.mode != mode }
            if rest.count > 1 {
                let total = rest.reduce(CGFloat.zero) { $0 + $1.weight }
                for j in rest.indices { rest[j].weight /= total }
                groups.insert(rest, at: i)
            }
            if active == mode { active = rest.first?.mode }
        } else if active == mode {
            active = previous?.parts.first { $0.mode != mode }?.mode
        }
        if detachedActive || previous?.parts.contains(where: { $0.mode == mode }) == true {
            previous = nil
        }
    }

    mutating func split(_ target: SidebarMode, adding mode: SidebarMode, above: Bool) {
        var parts = parts(for: target)
        let added: SidebarPart
        if let i = parts.firstIndex(where: { $0.mode == mode }) {
            added = parts.remove(at: i)
        } else {
            detach(mode)
            guard let i = parts.firstIndex(where: { $0.mode == target }) else { return }
            let half = max(parts[i].weight / 2, CGFloat.ulpOfOne)
            parts[i].weight = half
            added = SidebarPart(mode: mode, weight: half)
        }
        guard let i = parts.firstIndex(where: { $0.mode == target }) else { return }
        parts.insert(added, at: above ? i : parts.index(after: i))
        if let index = index(of: target) { groups[index] = parts }
        else { groups.append(parts) }
        previous = nil
        active = mode
    }
}
