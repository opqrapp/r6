import CoreGraphics
import Foundation

/// Pick by tree and tab order so generated UUIDs do not affect a replay.
func checkSeededPaneLayout(seed: UInt64) throws {
    var random = EditRandom(state: seed)
    for trial in 1...8 {
        var layout = PaneLayout()
        precondition(layout.newTab(UUID()))
        let bounds = CGRect(x: 12, y: 32, width: random.pick([1055, 1440, 2100]),
                            height: random.pick([720, 1200, 1800]))
        for step in 1...100 {
            let context = "pane seed \(seed) trial \(trial) step \(step)"
            let before = layout
            let tab = random.pick(before.tabIDs)
            let source = before.group(for: tab)!
            let target = random.pick(before.groups)
            let direction = random.pick(PaneDirection.allCases)
            var expected = Set(before.tabIDs)
            let changed: Bool
            switch random.pick(Array(0...12)) {
            case 0:
                let id = UUID()
                changed = layout.newTab(id, in: target.id)
                if changed { expected.insert(id) }
            case 1:
                changed = layout.selectPreview()
                if changed {
                    if let previous = before.previewTabID { expected.remove(previous) }
                    let preview = layout.previewTabID!
                    precondition(layout.activeTab?.id == preview, context)
                    expected.insert(preview)
                }
            case 2:
                changed = layout.moveTab(tab, to: target.id)
                if changed { precondition(layout.group(for: tab)?.id == target.id, context) }
            case 3:
                changed = layout.splitTab(tab, beside: target.id, toward: direction, in: bounds)
                if changed { precondition(layout.activeTab?.id == tab, context) }
            case 4:
                changed = layout.move(source.id, beside: target.id, toward: direction, in: bounds)
                if changed { precondition(layout.activeGroup == source, context) }
            case 5:
                changed = layout.swap(source.id, with: target.id)
                if changed { precondition(layout.activeGroup == source, context) }
            case 6:
                changed = layout.toggleZoom(target.id)
            case 7:
                let lines = layout.geometry(in: bounds).dividers
                let point = random.pick([CGPoint.zero, CGPoint(x: bounds.maxX, y: bounds.maxY)])
                changed = !lines.isEmpty && layout.resize(random.pick(lines).id, at: point, in: bounds)
            case 8:
                changed = layout.balance()
            case 9 where expected.count > 1:
                changed = layout.closeTab(tab)
                precondition(changed, context)
                expected.remove(tab)
            case 10 where expected.count > 1:
                precondition(layout.closeTab(tab), context)
                changed = layout.restoreTab(tab, from: before, in: bounds)
                precondition(changed && layout.activeTab?.id == tab && layout.tabIDs == before.tabIDs, context)
                precondition(layout.tree == before.tree, context)
            case 11:
                let data = try PropertyListEncoder().encode(layout)
                layout = try PropertyListDecoder().decode(PaneLayout.self, from: data)
                changed = false
            default:
                let id = UUID()
                changed = layout.split(target.id, adding: id, toward: direction, in: bounds)
                if changed { expected.insert(id) }
            }

            precondition(changed || layout == before, context)
            precondition(layout.isValid && Set(layout.tabIDs) == expected, context)
            let geometry = layout.geometry(in: bounds, ignoringZoom: true)
            precondition(!geometry.compact && geometry.frames.count == layout.groups.count, context)
            for group in layout.groups {
                try checkNeighbors(group.id, geometry: geometry, bounds: bounds, context: context)
            }
        }
    }
    print("pane seed", seed, "8 × 100 steps passed")
}

private struct PaneNeighborFailure: Error {
    let context: String
    let direction: PaneDirection
    let source: CGRect
    let target: CGRect?
}

private func checkNeighbors(_ id: UUID, geometry: PaneGeometry, bounds: CGRect, context: String) throws {
    let source = geometry.frames[id]!
    let thickness = PaneLayout.dividerWidth
    for direction in PaneDirection.allCases {
        let target = geometry.neighbor(of: id, toward: direction).flatMap { geometry.frames[$0] }
        let offset: CGVector
        switch direction {
        case .left: offset = CGVector(dx: -thickness, dy: 0)
        case .right: offset = CGVector(dx: thickness, dy: 0)
        case .up: offset = CGVector(dx: 0, dy: -thickness)
        case .down: offset = CGVector(dx: 0, dy: thickness)
        }
        let shifted = source.offsetBy(dx: offset.dx, dy: offset.dy)
        let contact = target.map { shifted.intersection($0) }
        // Inside the window, crossing one divider must reach a common edge of positive length.
        if bounds.contains(shifted) {
            if let contact, !contact.isNull, contact.width > 0 || contact.height > 0 { continue }
        } else if target == nil {
            continue
        }
        throw PaneNeighborFailure(context: context, direction: direction, source: source, target: target)
    }
}
