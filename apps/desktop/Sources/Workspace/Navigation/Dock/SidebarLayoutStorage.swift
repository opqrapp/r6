import Foundation

extension SidebarLayoutModel {
    static let defaultsKey = "r6.sidebar.layout.1"

    static func load(from defaults: UserDefaults = .standard, hasFavorites: Bool = false) -> Self {
        let layout: Self
        if let data = defaults.data(forKey: defaultsKey) {
            guard data.count <= 8192 else { return Self() }
            let decoder = PropertyListDecoder()
            if let stored = try? decoder.decode(Self.self, from: data) {
                return stored.isValid ? stored : Self()
            }
            guard let legacy = try? decoder.decode(LegacySidebar.self, from: data),
                  let migrated = legacy.migrate(from: defaults, hasFavorites: hasFavorites) else { return Self() }
            layout = migrated
        } else {
            let old = LegacyExplorerLayout(defaults: defaults, hasFavorites: hasFavorites)
            guard old.configured else { return Self() }
            var fresh = Self()
            fresh.hide(.pins)
            fresh.install([.pins], weights: [1], on: .right, explorer: old)
            layout = fresh
        }
        layout.save(to: defaults)
        return layout
    }

    func save(to defaults: UserDefaults = .standard) {
        guard isValid, let data = try? PropertyListEncoder().encode(self), data.count <= 8192 else {
            assertionFailure("Invalid sidebar arrangement")
            return
        }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    fileprivate mutating func install(_ tools: [SidebarMode], weights: [CGFloat], on side: SidebarSide,
                                      explorer old: LegacyExplorerLayout?) {
        var modes = tools
        var sizes = weights
        if let old, let i = modes.firstIndex(of: .pins) {
            if old.treeClosed {
                if old.open { modes[i] = .favorites }
                else {
                    modes.remove(at: i)
                    sizes.remove(at: i)
                }
            } else if old.open {
                let favorite = sizes[i] * old.fraction(of: sizes[i])
                sizes[i] -= favorite
                let index = old.above ? i : modes.index(after: i)
                modes.insert(.favorites, at: index)
                sizes.insert(favorite, at: index)
            }
        }
        guard let first = modes.first else { return }
        show(first)
        for (top, bottom) in zip(modes, modes.dropFirst()) {
            move(bottom, to: .split(top, above: false))
        }
        resize(side, weights: sizes)
        focus(modes.contains(.pins) ? .pins : first)
    }
}

/// During migration only the selected tool in each old slot participates in
/// the split. Its inactive replacements become independent tools.
private struct LegacySidebar: Decodable {
    struct Slot: Decodable {
        let members: Set<SidebarMode>
        let shown: SidebarMode?
        let weight: CGFloat
    }

    struct Column: Decodable {
        let icons: [SidebarMode]
        let slots: [Slot]
        let focused: SidebarMode?
        let full: SidebarMode?

        var isValid: Bool {
            var remaining = Set(icons)
            for slot in slots {
                guard !slot.members.isEmpty, slot.members.isSubset(of: remaining),
                      slot.weight.isFinite, slot.weight > 0 else { return false }
                if let shown = slot.shown, !slot.members.contains(shown) { return false }
                remaining.subtract(slot.members)
            }
            if let focused, !slots.contains(where: { $0.shown == focused }) { return false }
            if let full, !icons.contains(full) { return false }
            let sum = slots.reduce(CGFloat.zero) { $0 + $1.weight }
            return slots.isEmpty || abs(sum - 1) < 1e-9
        }
    }

    let left: Column
    let right: Column

    func migrate(from defaults: UserDefaults, hasFavorites: Bool) -> SidebarLayoutModel? {
        let icons = left.icons + right.icons
        let combined = !icons.contains(.favorites)
        let expected = SidebarMode.allCases.filter { !combined || $0 != .favorites }
        guard icons.count == expected.count, Set(icons) == Set(expected), left.isValid, right.isValid else { return nil }
        var layout = SidebarLayoutModel()
        layout.hide(.pins)
        for (side, column) in [(SidebarSide.left, left), (.right, right)] {
            var order = column.icons
            if combined, let i = order.firstIndex(of: .pins) {
                order.insert(.favorites, at: order.index(after: i))
            }
            for (index, mode) in order.enumerated() {
                layout.move(mode, to: .icons(side, index: index), reveal: false)
            }
        }
        for (side, column) in [(SidebarSide.left, left), (.right, right)] {
            let open = column.slots.filter { $0.shown != nil }
            let modes = open.compactMap(\.shown)
            let old = combined ? LegacyExplorerLayout(defaults: defaults, hasFavorites: hasFavorites) : nil
            layout.install(modes, weights: open.map(\.weight), on: side, explorer: old)
            if let focused = column.focused { layout.focus(focused) }
            if let full = column.full { layout.move(full, to: .full(side)) }
        }
        return layout.isValid ? layout : nil
    }
}

private struct LegacyExplorerLayout {
    let configured: Bool
    let above: Bool
    let treeClosed: Bool
    let open: Bool
    let height: CGFloat

    init(defaults: UserDefaults, hasFavorites: Bool) {
        let first = "r6.explorer.pinsFirst"
        let closed = "r6.explorer.treeClosed"
        let pins = "r6.explorer.pinsOpen"
        let size = "r6.explorer.pinHeight"
        configured = [first, closed, pins, size].contains { defaults.object(forKey: $0) != nil }
        above = defaults.bool(forKey: first)
        treeClosed = defaults.bool(forKey: closed)
        open = defaults.object(forKey: pins) == nil ? hasFavorites : defaults.bool(forKey: pins)
        let saved = defaults.double(forKey: size)
        height = saved.isFinite && saved >= 22 ? saved : 88
    }

    func fraction(of weight: CGFloat) -> CGFloat {
        // Only the list height survived. Estimate its share at the original
        // 600pt column height, including the panel's own 24pt header.
        let available = max(1, 600 * weight - 7)
        return min(0.8, max(0.1, (height + 24) / available))
    }
}
