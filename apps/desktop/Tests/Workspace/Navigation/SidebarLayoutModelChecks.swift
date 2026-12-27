import Foundation

func checkSidebarLayoutModel() {
    var layout = SidebarLayoutModel()
    precondition(layout.icons(.left).isEmpty && layout.icons(.right) == SidebarMode.allCases)
    precondition(layout.visible(.left).isEmpty && layout.visible(.right) == [.pins])
    for mode in SidebarMode.allCases {
        layout.show(mode)
        precondition(layout.visible(.right) == [mode] && layout.weights(.right) == [1])
        precondition(!layout.canRestore(.right))
    }
    layout.show(.search)
    layout.move(.favorites, to: .split(.search, above: false))
    layout.resize(.right, weights: [3, 1])
    layout.move(.settings, to: .full(.left))
    checkSearchGroup(layout)
    checkPanelMoves(layout)
    checkIndependentIconOrder(layout)
    checkFullHeight(layout)
    checkInvalidPanelMoves(layout)
    checkSidebarPersistence(layout)
    checkLegacySidebarGroups()
    print("사이드바 분할 묶음 전환·단독 이동·기존 배치 복원 통과")
}

private func checkSearchGroup(_ original: SidebarLayoutModel) {
    var layout = original
    for mode in [SidebarMode.search, .favorites] {
        layout.show(.pins)
        precondition(layout.visible(.right) == [.pins] && layout.weights(.right) == [1])
        layout.hide(mode)
        precondition(layout.visible(.right) == [.pins])
        layout.show(mode)
        precondition(layout.visible(.right) == [.search, .favorites])
        precondition(layout.weights(.right) == [0.75, 0.25] && layout.preferred(.right) == mode)
        precondition(layout.visible(.left) == [.settings] && !layout.canRestore(.right))
        layout.hide(.search)
        precondition(layout.visible(.right).isEmpty && layout.preferred(.right) == nil)
    }

    layout.show(.pins)
    layout.move(.comments, to: .split(.pins, above: true))
    layout.resize(.right, weights: [1, 1])
    layout.show(.favorites)
    // In a compact window only the preferred member gets space.
    layout.focus(.search)
    precondition(layout.preferred(.right) == .search && layout.weights(.right) == [0.75, 0.25])
    layout.show(.comments)
    precondition(layout.visible(.right) == [.comments, .pins] && layout.weights(.right) == [0.5, 0.5])
    let beforeSearch = layout
    layout.show(.search)
    layout.hide(.settings)
    layout.restore(.right, from: beforeSearch)
    precondition(layout.visible(.left).isEmpty && layout.visible(.right) == [.comments, .pins])
    layout.move(.comments, to: .full(.right))
    let maximized = layout
    layout.show(.search)
    precondition(layout.visible(.right) == [.search, .favorites] && layout.weights(.right) == [0.75, 0.25])
    layout.resize(.right, weights: [1, 3])
    layout.restore(.right, from: maximized)
    precondition(layout.canRestore(.right))
    layout.restore(.right)
    precondition(layout.visible(.right) == [.comments, .pins])
    layout.show(.search)
    precondition(layout.weights(.right) == [0.25, 0.75])
}

private func checkPanelMoves(_ original: SidebarLayoutModel) {
    var layout = original
    layout.move(.favorites, to: .icons(.right, index: 0))
    precondition(layout.icons(.right) == [.favorites, .pins, .search, .organizations, .comments])
    layout.move(.favorites, to: .icons(.right, index: 2))
    precondition(layout.icons(.right) == [.pins, .search, .favorites, .organizations, .comments])
    precondition(layout.visible(.right) == [.search, .favorites] && layout.weights(.right) == [0.75, 0.25])
    layout.move(.favorites, to: .split(.search, above: true))
    precondition(layout.visible(.right) == [.favorites, .search] && layout.weights(.right) == [0.25, 0.75])

    layout.move(.comments, to: .split(.search, above: false))
    precondition(layout.weights(.right) == [0.25, 0.375, 0.375])
    layout.move(.search, to: .split(.settings, above: true))
    precondition(layout.visible(.left) == [.search, .settings])
    precondition(layout.visible(.right) == [.favorites, .comments])
    precondition(sameHeights(layout.weights(.right), [0.4, 0.6]))

    layout.move(.favorites, to: .icons(.left, index: 0))
    precondition(layout.visible(.left) == [.favorites] && layout.visible(.right) == [.comments])
    layout.show(.settings)
    precondition(layout.visible(.left) == [.search, .settings])
    layout.move(.search, to: .icons(.right, index: 0), reveal: false)
    precondition(layout.visible(.left) == [.settings] && layout.visible(.right) == [.comments])
    layout.show(.search)
    precondition(layout.visible(.right) == [.search])

    // Pull just one member out of an inactive group on the same side.
    layout = original
    layout.show(.pins)
    layout.move(.favorites, to: .split(.pins, above: false))
    precondition(layout.visible(.right) == [.pins, .favorites])
    layout.show(.search)
    precondition(layout.visible(.right) == [.search])
    layout.show(.favorites)
    precondition(layout.visible(.right) == [.pins, .favorites])
}

private func checkIndependentIconOrder(_ original: SidebarLayoutModel) {
    // Reordering any icon can separate a pair of split tools, even while hidden.
    var layout = original
    layout.show(.pins)
    layout.move(.comments, to: .split(.pins, above: true))
    precondition(layout.icons(.right) == original.icons(.right))
    let order = layout.icons(.right)
    for mode in order {
        for index in order.indices {
            var next = layout
            var expected = order.filter { $0 != mode }
            expected.insert(mode, at: index)
            next.move(mode, to: .icons(.right, index: index))
            precondition(next.icons(.right) == expected)
            precondition(next.visible(.right) == [.comments, .pins])
            precondition(next.preferred(.right) == .comments && next.weights(.right) == [0.5, 0.5])
            next.show(.favorites)
            precondition(next.visible(.right) == [.search, .favorites] && next.weights(.right) == [0.75, 0.25])
            next.hide(.search)
            precondition(next.visible(.right).isEmpty && next.icons(.right) == expected)
        }
    }

    // A cross-column drop transfers one tool and leaves both other splits alone.
    layout.move(.organizations, to: .split(.settings, above: false))
    layout.move(.search, to: .icons(.left, index: 1))
    precondition(layout.icons(.left) == [.settings, .search, .organizations])
    precondition(layout.visible(.left) == [.settings, .organizations])
    precondition(layout.visible(.right) == [.comments, .pins])
    layout.show(.favorites)
    precondition(layout.visible(.right) == [.favorites])
    layout.show(.search)
    precondition(layout.visible(.left) == [.search])
}

private func checkFullHeight(_ original: SidebarLayoutModel) {
    var layout = original
    layout.move(.favorites, to: .full(.right))
    precondition(layout.canRestore(.right) && layout.visible(.right) == [.favorites])
    layout.restore(.right)
    precondition(layout == original)
    layout.move(.favorites, to: .full(.right))
    layout.move(.favorites, to: .full(.left))
    precondition(layout.visible(.left) == [.favorites] && layout.visible(.right) == [.search])
    precondition(!layout.canRestore(.right))

    layout = original
    layout.move(.settings, to: .full(.right))
    precondition(layout.canRestore(.right) && layout.visible(.right) == [.settings])
    layout.restore(.right)
    precondition(layout.visible(.right) == [.search, .favorites] && layout.weights(.right) == [0.75, 0.25])
    layout.move(.settings, to: .full(.right))
    layout.show(.favorites)
    precondition(layout.visible(.right) == [.search, .favorites] && !layout.canRestore(.right))

    // Editing a previous group cannot make the restore button duplicate a panel.
    layout.move(.pins, to: .full(.right))
    layout.move(.search, to: .icons(.left, index: 0))
    precondition(!layout.canRestore(.right) && layout.visible(.right) == [.pins])
    layout.restore(.right)
    precondition(layout.visible(.right) == [.pins] && layout.isValid)
}

private func checkInvalidPanelMoves(_ original: SidebarLayoutModel) {
    var layout = original
    layout.move(.pins, to: .icons(.left, index: -1))
    layout.move(.settings, to: .icons(.right, index: Int.max))
    layout.move(.search, to: .split(.search, above: true))
    layout.move(.search, to: .split(.pins, above: true))
    layout.focus(.pins)
    for invalid: [CGFloat] in [[], [1], [1, .nan], [.infinity, 1], [0, 1], [1, -1]] {
        layout.resize(.right, weights: invalid)
    }
    precondition(layout == original)
}

private func checkSidebarPersistence(_ original: SidebarLayoutModel) {
    let suite = "r6.sidebar.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var layout = original
    layout.move(.favorites, to: .icons(.right, index: 0))
    layout.show(.pins)
    layout.move(.comments, to: .split(.pins, above: true))
    layout.move(.comments, to: .full(.right))
    layout.save(to: defaults)
    var restored = SidebarLayoutModel.load(from: defaults)
    precondition(restored == layout && restored.canRestore(.right))
    restored.restore(.right)
    precondition(restored.visible(.right) == [.comments, .pins])
    restored.show(.search)
    precondition(restored.icons(.right) == [.favorites, .pins, .search, .organizations, .comments])
    precondition(restored.visible(.right) == [.search, .favorites] && restored.weights(.right) == [0.75, 0.25])

    let key = SidebarLayoutModel.defaultsKey
    let data = defaults.data(forKey: key)!
    var saved = try! PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
    var damaged = saved
    var right = damaged["right"] as! [String: Any]
    var groups = right["groups"] as! [[[String: Any]]]
    groups[0][0]["weight"] = 0.1
    right["groups"] = groups
    damaged["right"] = right
    let badSum = try! PropertyListSerialization.data(fromPropertyList: damaged, format: .binary, options: 0)
    saved["left"] = saved["right"]
    let duplicate = try! PropertyListSerialization.data(fromPropertyList: saved, format: .binary, options: 0)
    for invalid in [duplicate, badSum, Data([0]), Data(repeating: 0, count: 8193)] {
        defaults.set(invalid, forKey: key)
        precondition(SidebarLayoutModel.load(from: defaults) == SidebarLayoutModel())
    }
}

private func sameHeights(_ actual: [CGFloat], _ expected: [CGFloat]) -> Bool {
    actual.count == expected.count && zip(actual, expected).allSatisfy { abs($0 - $1) < 1e-9 }
}

private func checkLegacySidebarGroups() {
    let suite = "r6.sidebar.legacy." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let key = SidebarLayoutModel.defaultsKey
    let fresh = SidebarLayoutModel.load(from: defaults, hasFavorites: true)
    precondition(fresh.visible(.right) == [.pins] && defaults.object(forKey: key) == nil)

    defaults.set(true, forKey: "r6.explorer.pinsFirst")
    defaults.set(176, forKey: "r6.explorer.pinHeight")
    var migrated = SidebarLayoutModel.load(from: defaults, hasFavorites: true)
    precondition(migrated.visible(.right) == [.favorites, .pins])
    precondition(sameHeights(migrated.weights(.right), [200 / 593, 393 / 593]))
    defaults.set(false, forKey: "r6.explorer.pinsOpen")
    precondition(SidebarLayoutModel.load(from: defaults) == migrated)
    defaults.removeObject(forKey: key)
    migrated = SidebarLayoutModel.load(from: defaults, hasFavorites: true)
    precondition(migrated.visible(.right) == [.pins])
    migrated.show(.favorites)
    precondition(migrated.visible(.right) == [.favorites])

    let left: [String: Any] = [
        "icons": ["comments", "pins", "search"], "focused": "pins", "full": "search",
        "slots": [
            ["members": ["pins"], "shown": "pins", "weight": 0.75],
            ["members": ["comments"], "shown": "comments", "weight": 0.25]
        ]
    ]
    let right: [String: Any] = [
        "icons": ["settings", "organizations"],
        "slots": [["members": ["settings"], "shown": "settings", "weight": 1.0]]
    ]
    let old = try! PropertyListSerialization.data(fromPropertyList: ["left": left, "right": right],
                                                   format: .binary, options: 0)
    defaults.set(old, forKey: key)
    migrated = SidebarLayoutModel.load(from: defaults, hasFavorites: true)
    precondition(migrated.icons(.left) == [.comments, .pins, .favorites, .search])
    precondition(migrated.visible(.left) == [.search] && migrated.canRestore(.left))
    migrated.restore(.left)
    precondition(migrated.visible(.left) == [.pins, .comments])
    precondition(sameHeights(migrated.weights(.left), [0.75, 0.25]))
    precondition(migrated.visible(.right) == [.settings])

    let mixed: [String: Any] = [
        "icons": ["comments", "pins", "search", "favorites"], "focused": "favorites",
        "slots": [
            ["members": ["pins", "search"], "shown": "search", "weight": 0.5],
            ["members": ["favorites"], "shown": "favorites", "weight": 0.25],
            ["members": ["comments"], "weight": 0.25]
        ]
    ]
    let six = try! PropertyListSerialization.data(fromPropertyList: ["left": mixed, "right": right],
                                                  format: .binary, options: 0)
    defaults.set(six, forKey: key)
    migrated = SidebarLayoutModel.load(from: defaults)
    precondition(migrated.visible(.left) == [.search, .favorites] && migrated.preferred(.left) == .favorites)
    let converted = defaults.data(forKey: key)!
    precondition(converted != six && SidebarLayoutModel.load(from: defaults) == migrated)
    precondition(defaults.data(forKey: key) == converted)
    for mode in [SidebarMode.pins, .comments] {
        migrated.show(mode)
        precondition(migrated.visible(.left) == [mode])
        migrated.show(.search)
        precondition(migrated.visible(.left) == [.search, .favorites])
        precondition(sameHeights(migrated.weights(.left), [2 / 3, 1 / 3]))
    }
}
