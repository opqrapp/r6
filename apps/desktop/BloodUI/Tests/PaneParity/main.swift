import Foundation

// Use the original desktop layout as the oracle. Only stable ordinals cross
// the test boundary, never UUIDs or screen-dependent window coordinates.
let directions: [PaneDirection] = [.right, .down, .left, .up]
let bounds = CGRect(x: 0, y: 0, width: 3200, height: 2000)
let tabs = (1...4).map { _ in UUID() }

func ordinal(_ tab: UUID) -> Int { tabs.firstIndex(of: tab)! + 1 }
func order(_ layout: PaneLayout) -> Int {
    layout.groups.reduce(0) { $0 * 10 + ordinal($1.active) }
}

print("namespace outline")
print("priv fn desktop_pane_cases() -> Vec<Vec<u64>> {")
print("    let cases = Vec.new<Vec<u64>>()")
for code in 0..<64 {
    var layout = PaneLayout()
    precondition(layout.newTab(tabs[0]))
    for step in 0..<3 {
        let direction = directions[(code >> (2 * step)) & 3]
        precondition(layout.split(layout.activePane!, adding: tabs[step + 1], toward: direction, in: bounds))
    }
    var swap = layout
    let source = layout.group(for: tabs[0])!.id
    precondition(swap.toggleZoom(swap.activePane!))
    precondition(swap.swap(source, with: swap.activePane!))
    var row = [code, order(layout), order(swap), ordinal(swap.activeTab!.id), swap.zoomed == nil ? 0 : 1]
    for tab in tabs {
        var copy = layout
        precondition(copy.selectTab(tab) && copy.closeTab(tab))
        row += [order(copy), ordinal(copy.activeTab!.id)]
    }
    for direction in directions {
        let neighbor = layout.neighbor(of: layout.activePane!, toward: direction, in: bounds)
        row.append(neighbor.map { ordinal(layout.group($0)!.active) } ?? 0)
    }
    print("    cases.push(\(row))")
}
print("    cases")
print("}")
