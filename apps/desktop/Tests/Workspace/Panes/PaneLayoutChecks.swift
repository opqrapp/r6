import CoreGraphics
import Foundation

private let paneArea = CGRect(x: 12, y: 32, width: 1_205, height: 805)

func checkPaneLayout() {
    checkPreviewLayout()
    checkTabMovement()
    checkPaneTabViewport()
    checkPaneLayoutRestore()
    var layout = PaneLayout()
    precondition(layout.tabs.isEmpty && layout.isValid)
    let first = UUID(), second = UUID(), third = UUID(), fourth = UUID()
    precondition(layout.newTab(first))
    let a = layout.activePane!
    precondition(layout.split(a, adding: second, toward: .right, in: paneArea))
    let b = layout.activePane!
    let divider = layout.geometry(in: paneArea).dividers[0]
    precondition(divider.vertical && divider.frame.midX == paneArea.midX)
    let point = CGPoint(x: paneArea.minX + 708 + PaneLayout.dividerWidth / 2, y: paneArea.midY)
    precondition(layout.resize(divider.id, at: point, in: paneArea))
    precondition(layout.split(b, adding: third, toward: .down, in: paneArea))
    let c = layout.activePane!
    let original = layout.geometry(in: paneArea)
    precondition(original.frames[a]?.width == 708 && original.frames[b]?.height == 400)
    precondition(original.frames[b]?.minY == paneArea.minY && original.frames[c]?.maxY == paneArea.maxY)
    precondition(original.dividers[0].ratio == 0.59)
    precondition(layout.neighbor(of: c, toward: .left, in: paneArea) == a)
    precondition(layout.neighbor(of: c, toward: .up, in: paneArea) == b)
    precondition(layout.neighbor(of: c, toward: .down, in: paneArea) == nil)
    precondition(layout.toggleZoom(c) && layout.newTab(fourth))
    precondition(layout.reorder(fourth, to: 0) && layout.group(c)?.tabs.first?.id == fourth)
    precondition(layout.selectTab(third) && layout.activePane == c)
    precondition(layout.geometry(in: paneArea).frames == [c: paneArea])
    precondition(layout.toggleZoom(c) && layout.geometry(in: paneArea) == original)
    precondition(layout.group(a)?.active == first && layout.group(b)?.active == second)

    let before = layout
    precondition(!layout.toggleZoom(fourth))
    precondition(!layout.move(c, beside: c, toward: .left, in: paneArea))
    precondition(!layout.split(c, adding: fourth, toward: .left, in: paneArea))
    precondition(!layout.split(c, adding: UUID(), toward: .left, in: paneArea))
    precondition(!layout.resize(divider.id, at: CGPoint(x: CGFloat.nan, y: 0), in: paneArea))
    let tiny = CGRect(x: 0, y: 32, width: 400, height: 250)
    precondition(!layout.move(c, beside: a, toward: .down, in: tiny) && layout == before)
    precondition(layout.geometry(in: tiny).compact && layout.geometry(in: tiny).frames == [c: tiny])
    precondition(layout.geometry(in: paneArea) == original)
    precondition(layout.swap(c, with: a))
    let swapped = layout.geometry(in: paneArea)
    precondition(swapped.frames[a] == original.frames[c] && swapped.frames[c] == original.frames[a])
    precondition(swapped.frames[b] == original.frames[b] && layout.group(c) == before.group(c))
    precondition(layout.swap(c, with: a))
    precondition(layout.move(c, beside: a, toward: .left, in: paneArea))
    let moved = layout.geometry(in: paneArea)
    precondition(moved.frames[b]?.minX == original.frames[b]?.minX && moved.frames[b]?.height == paneArea.height)
    precondition(moved.frames[c]?.minX == paneArea.minX && moved.frames[a]?.maxX == original.frames[a]?.maxX)
    precondition(layout.balance())
    let widths = layout.geometry(in: paneArea).frames.values.map(\.width)
    precondition(widths.max()! - widths.min()! <= 1)
    checkPaneSizes()
    checkPaneNeighbors()
    print("패널별 탭 전환·이동·분할·교환과 이전 배치 복원 통과")
}

private func checkTabMovement() {
    let a = UUID(), b = UUID(), c = UUID()
    var layout = PaneLayout()
    precondition(layout.newTab(a))
    let left = layout.activePane!
    let single = layout
    precondition(!layout.splitTab(a, beside: left, toward: .right, in: paneArea) && layout == single)
    precondition(layout.newTab(b) && layout.newTab(c))
    precondition(layout.splitTab(b, beside: left, toward: .right, in: paneArea))
    let right = layout.activePane!
    precondition(layout.group(left)?.active == c && layout.group(right)?.active == b)
    let before = layout
    precondition(!layout.moveTab(a, to: right, at: 2) && layout == before)
    precondition(!layout.splitTab(c, beside: right, toward: .down, in: .zero) && layout == before)
    precondition(layout.moveTab(a, to: right, at: 0))
    precondition(layout.group(right)?.tabs.map(\.id) == [a, b] && layout.activeTab?.id == a)
    precondition(layout.group(right)?.lastOpened == a && layout.group(left)?.lastOpened == c)
    precondition(layout.group(left)?.active == c && layout.tree == before.tree)
    precondition(layout.moveTab(c, to: right))
    precondition(layout.groups.count == 1 && layout.activePane == right && layout.tabIDs == [a, b, c])
    precondition(!layout.newTab(right) && !layout.newTab(c) && !layout.newTab(UUID(), in: left))
    for id in layout.tabIDs { precondition(layout.closeTab(id)) }
    precondition(layout == PaneLayout())
}

private func checkPreviewLayout() {
    let a = UUID(), b = UUID(), c = UUID()
    var layout = PaneLayout()
    precondition(layout.newTab(a, preview: true))
    let left = layout.activePane!
    precondition(layout.newTab(b) && layout.previewTabID == a)
    let saved = layout
    precondition(!layout.newTab(c, preview: true) && !layout.keepTab(b))
    precondition(!layout.split(left, adding: c, toward: .right, in: .zero) && layout == saved)
    precondition(layout.reorder(a, to: 1) && layout.previewTabID == a)
    precondition(layout.activeGroup?.lastOpened == b)
    precondition(layout.keepTab(a) && !layout.keepTab(a))
    precondition(layout.previewTabID == nil && layout.activeTab?.id == b)

    layout = saved
    precondition(layout.split(left, adding: c, toward: .right, in: paneArea))
    let right = layout.activePane!
    precondition(layout.selectPreview() && layout.group(left)?.previewTabID == a)
    let preview = layout.previewTabID!
    precondition(layout.focus(left) && layout.selectPreview())
    precondition(layout.tabIDs.count == 4 && !layout.tabIDs.contains(a) && layout.group(right)?.previewTabID == preview)
    precondition(layout.group(left)?.tabs.first?.id == layout.previewTabID)
    precondition(layout.group(left)?.lastOpened == layout.previewTabID)
    precondition(layout.keepTab(preview) && layout.group(right)?.previewTabID == nil)
    precondition(layout.closeTab(layout.previewTabID!) && layout.group(left)?.lastOpened == b)

    var full = PaneLayout()
    precondition(full.selectPreview())
    let original = full.activeTab!
    for _ in 1..<PaneLayout.tabLimit { precondition(full.newTab(UUID())) }
    precondition(full.selectPreview() && full.activeTab != original)
    precondition(full.keepTab(full.activeTab!.id) && !full.selectPreview())
    precondition(full.tabs.count == PaneLayout.tabLimit && full.isValid)
}

private func checkPaneSizes() {
    for direction in PaneDirection.allCases {
        var layout = PaneLayout()
        precondition(layout.newTab(UUID()))
        let a = layout.activePane!
        precondition(layout.split(a, adding: UUID(), toward: direction, in: paneArea))
        let b = layout.activePane!
        precondition(layout.neighbor(of: a, toward: direction, in: paneArea) == b)
        let divider = layout.geometry(in: paneArea).dividers[0]
        precondition(layout.resize(divider.id, at: .zero, in: paneArea))
        let frames = layout.geometry(in: paneArea).frames
        precondition(frames.values.allSatisfy {
            $0.width >= PaneLayout.minimumSize.width && $0.height >= PaneLayout.minimumSize.height
        })
        precondition(!frames[a]!.intersects(frames[b]!))
    }
}

private func checkPaneNeighbors() {
    var layout = PaneLayout()
    precondition(layout.newTab(UUID()))
    let left = layout.activePane!
    precondition(layout.split(left, adding: UUID(), toward: .right, in: paneArea))
    let right = layout.activePane!
    precondition(layout.split(right, adding: UUID(), toward: .down, in: paneArea))
    precondition(layout.neighbor(of: left, toward: .up, in: paneArea) == nil)
    precondition(layout.neighbor(of: left, toward: .down, in: paneArea) == nil)
    precondition(layout.neighbor(of: left, toward: .right, in: paneArea) == right)

    precondition(layout.split(left, adding: UUID(), toward: .right, in: paneArea))
    let middle = layout.activePane!
    precondition(layout.split(left, adding: UUID(), toward: .down, in: paneArea))
    precondition(layout.balance())
    let tall = CGRect(x: 0, y: 0, width: 900, height: 1_400)
    precondition(layout.neighbor(of: left, toward: .right, in: tall) == middle)
    precondition(layout.neighbor(of: right, toward: .left, in: tall) == middle)
}
