import CoreGraphics
import Foundation

private let paneArea = CGRect(x: 12, y: 32, width: 1_205, height: 805)

func checkPaneLayout() {
    checkPreviewLayout()
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()
    var layout = PaneLayout()
    precondition(layout.tabs.isEmpty && layout.isValid)
    precondition(layout.newTab(a))
    let home = layout.activeTab!.id
    precondition(layout.split(a, adding: b, toward: .right, in: paneArea))
    let divider = layout.geometry(in: paneArea).dividers[0]
    precondition(divider.vertical && divider.frame.midX == paneArea.midX)
    let point = CGPoint(x: paneArea.minX + 708 + PaneLayout.dividerWidth / 2, y: paneArea.midY)
    precondition(layout.resize(divider.id, at: point, in: paneArea))
    precondition(layout.split(b, adding: c, toward: .down, in: paneArea))
    let original = layout.geometry(in: paneArea)
    precondition(original.frames[a]?.width == 708 && original.frames[b]?.height == 400)
    precondition(original.frames[b]?.minY == paneArea.minY && original.frames[c]?.maxY == paneArea.maxY)
    precondition(original.dividers[0].ratio == 0.59)
    precondition(layout.neighbor(of: c, toward: .left, in: paneArea) == a)
    precondition(layout.neighbor(of: c, toward: .up, in: paneArea) == b)
    precondition(layout.neighbor(of: c, toward: .down, in: paneArea) == nil)
    precondition(layout.toggleZoom(c))
    precondition(layout.newTab(d))
    let other = layout.activeTab!.id
    precondition(layout.reorder(other, to: 0) && layout.tabs.first?.id == other)
    precondition(layout.selectTab(home) && layout.activePane == c)
    precondition(layout.geometry(in: paneArea).frames == [c: paneArea])
    precondition(layout.toggleZoom(c) && layout.geometry(in: paneArea) == original)
    checkPaneClosures(layout, a, b, c)
    checkPaneArchive(layout, a, b, c)

    let before = layout
    precondition(!layout.toggleZoom(d) && layout == before)
    precondition(!layout.move(c, beside: c, toward: .left, in: paneArea))
    precondition(!layout.split(c, adding: d, toward: .left, in: paneArea))
    precondition(!layout.split(c, adding: UUID(), toward: .left, in: paneArea))
    precondition(!layout.send(c, to: home, in: paneArea))
    precondition(!layout.resize(divider.id, at: CGPoint(x: CGFloat.nan, y: 0), in: paneArea))
    let tiny = CGRect(x: 0, y: 32, width: 400, height: 250)
    precondition(!layout.send(c, to: other, in: tiny) && layout == before)
    precondition(layout.geometry(in: tiny).compact && layout.geometry(in: tiny).frames == [c: tiny])
    precondition(layout.geometry(in: paneArea) == original)
    precondition(layout.swap(c, with: a))
    let swapped = layout.geometry(in: paneArea)
    precondition(swapped.frames[a] == original.frames[c] && swapped.frames[c] == original.frames[a])
    precondition(swapped.frames[b] == original.frames[b])
    precondition(layout.swap(c, with: a))
    precondition(layout.move(c, beside: a, toward: .left, in: paneArea))
    let moved = layout.geometry(in: paneArea)
    precondition(moved.frames[b]?.minX == original.frames[b]?.minX && moved.frames[b]?.height == paneArea.height)
    precondition(moved.frames[c]?.minX == paneArea.minX && moved.frames[a]?.maxX == original.frames[a]?.maxX)
    precondition(layout.balance())
    let widths = layout.geometry(in: paneArea).frames.values.map(\.width)
    precondition(widths.max()! - widths.min()! <= 1)
    precondition(layout.send(c, to: other, in: paneArea))
    precondition(layout.activePane == a && layout.activeTab?.id == home)
    precondition(layout.selectTab(other) && layout.activePane == c)
    precondition(layout.geometry(in: paneArea).frames[c]?.maxX == paneArea.maxX)
    precondition(layout.detach(c) && layout.activePane == c && layout.tabs.count == 3)
    let narrow = CGRect(x: 0, y: 32, width: 400, height: 600)
    precondition(layout.send(c, to: other, in: narrow))
    precondition(layout.tabs.count == 2 && layout.activeTab?.id == other && layout.activePane == c)
    precondition(layout.geometry(in: narrow).frames[c]?.maxY == narrow.maxY)
    checkPaneSizes()
    print("패널 분할·배치·교환·창 크기·탭 이동과 이전 배치 복원 통과")
}

private func checkPreviewLayout() {
    let a = UUID(), b = UUID(), c = UUID()
    var layout = PaneLayout()
    precondition(layout.newTab(a, preview: true))
    let preview = layout.activeTab!.id
    precondition(layout.newTab(b) && layout.previewPane == a)
    let saved = layout
    precondition(!layout.newTab(c, preview: true) && !layout.keepTab(layout.activeTab!.id))
    precondition(!layout.split(a, adding: c, toward: .right, in: .zero) && layout == saved)
    precondition(layout.reorder(preview, to: 1) && layout.previewTabID == preview)
    precondition(layout.keepTab(preview) && !layout.keepTab(preview))
    precondition(layout.previewPane == nil && layout.activePane == b)

    layout = saved
    precondition(layout.split(a, adding: c, toward: .right, in: paneArea))
    precondition(layout.previewTabID == nil && layout.close(c) && layout.previewTabID == nil)
    layout = saved
    precondition(layout.send(b, to: preview, in: paneArea) && layout.previewTabID == nil)
    precondition(layout.tabs.count == 1 && layout.activeTab?.panes == [a, b])

    var destination = PaneLayout()
    precondition(destination.restoreTab(preview, from: saved) && destination.previewPane == a)
    precondition(destination.close(a) && destination == PaneLayout())
    precondition(destination.newTab(c, preview: true))
    precondition(destination.restoreTab(preview, from: saved) && destination.previewPane == c)
    precondition(destination.activePane == a && destination.closeTab(preview) && destination.previewPane == c)

    guard let data = try? PropertyListEncoder().encode(saved),
          let decoded = try? PropertyListDecoder().decode(PaneLayout.self, from: data) else {
        preconditionFailure("임시 탭 복원 실패")
    }
    precondition(decoded == saved && decoded.previewPane == a)

    var full = PaneLayout()
    precondition(full.selectPreview())
    let original = full.activeTab!
    for _ in 1..<PaneLayout.tabLimit { precondition(full.newTab(UUID())) }
    precondition(full.selectPreview() && full.activeTab == original)
    precondition(full.keepTab(original.id) && !full.selectPreview())
    precondition(full.tabs.count == PaneLayout.tabLimit && full.activeTab == original)
}

private func checkPaneClosures(_ saved: PaneLayout, _ a: UUID, _ b: UUID, _ c: UUID) {
    var layout = saved
    let home = layout.activeTab!.id
    precondition(layout.close(c) && layout.activePane == b)
    precondition(layout.restore(c, from: saved, in: paneArea) && layout == saved)
    precondition(layout.close(a))
    precondition(layout.restore(a, from: saved, in: paneArea) && layout.activePane == a)
    precondition(layout.geometry(in: paneArea) == saved.geometry(in: paneArea))
    precondition(layout.closeTab(home))
    precondition(layout.restoreTab(home, from: saved) && layout == saved)
    precondition(!layout.restoreTab(home, from: saved) && layout == saved)
    var zoomed = saved
    precondition(zoomed.toggleZoom(c) && zoomed.close(a) && zoomed.close(b))
    precondition(zoomed.activeTab?.zoomed == c && zoomed.toggleZoom(c))
    precondition(zoomed.activeTab?.zoomed == nil && !zoomed.toggleZoom(c))
    precondition(layout.close(c) && layout.close(b))
    precondition(layout.restore(c, from: saved, in: paneArea))
    precondition(layout.activeTab?.id != home && layout.activeTab?.panes == [c])
    for pane in layout.panes { precondition(layout.close(pane)) }
    precondition(layout == PaneLayout())
}

private func checkPaneArchive(_ saved: PaneLayout, _ a: UUID, _ b: UUID, _ c: UUID) {
    guard let data = try? JSONEncoder().encode(saved),
          let object = String(data: data, encoding: .utf8) else { preconditionFailure("배치 인코딩 실패") }
    let restored = try? JSONDecoder().decode(PaneLayout.self, from: data)
    precondition(restored == saved)
    let duplicate = object.replacingOccurrences(of: a.uuidString, with: b.uuidString)
    let damaged = try? JSONDecoder().decode(PaneLayout.self, from: Data(duplicate.utf8))
    precondition(damaged == nil)

    // Old archives kept the original tree even for panels displayed outside the split.
    struct PreviousTab: Encodable {
        let id: UUID
        let tree: PaneTree
        let active: UUID
        let floating: [UUID: CGRect]
        let minimized: Set<UUID>
        let stacking: [UUID]
    }
    struct PreviousLayout: Encodable {
        let tabs: [PreviousTab]
        let selection: UUID
    }
    let tab = saved.activeTab!
    let previous = PreviousTab(id: tab.id, tree: tab.tree, active: c, floating: [a: paneArea, c: paneArea],
                               minimized: [a], stacking: [a, c])
    let archive = PreviousLayout(tabs: [previous], selection: tab.id)
    guard let oldData = try? PropertyListEncoder().encode(archive),
          let layout = try? PropertyListDecoder().decode(PaneLayout.self, from: oldData) else {
        preconditionFailure("기존 창 배치 복원 실패")
    }
    precondition(layout.activeTab == tab && layout.panes == [a, b, c] && layout.previewTabID == nil)
    precondition(layout.geometry(in: paneArea) == saved.geometry(in: paneArea))
    guard let encoded = try? PropertyListEncoder().encode(layout),
          let plist = try? PropertyListSerialization.propertyList(from: encoded, format: nil) as? [String: Any],
          let tabs = plist["tabs"] as? [[String: Any]] else { preconditionFailure("창 배치 저장 실패") }
    precondition(tabs.count == 1 && Set(tabs[0].keys) == ["id", "tree", "active"])
    for invalid in [tab.id, UUID()] {
        var damaged = plist
        damaged["previewTabID"] = invalid.uuidString
        guard let data = try? PropertyListSerialization.data(fromPropertyList: damaged, format: .binary, options: 0)
        else { preconditionFailure("임시 탭 검사 데이터 생성 실패") }
        precondition((try? PropertyListDecoder().decode(PaneLayout.self, from: data)) == nil)
    }
}

private func checkPaneSizes() {
    let a = UUID(), b = UUID()
    for direction in PaneDirection.allCases {
        var layout = PaneLayout()
        precondition(layout.newTab(a) && layout.split(a, adding: b, toward: direction, in: paneArea))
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
