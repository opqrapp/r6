import CoreGraphics
import Foundation

private let paneArea = CGRect(x: 12, y: 32, width: 1_205, height: 805)

func checkPaneLayout() {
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
    checkFloatingPanes(layout, a, b, c)

    let before = layout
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
    print("패널 분할·배치·교환·창 크기·띄우기·탭 이동과 닫기 복원 통과")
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
    precondition(layout.close(c) && layout.close(b))
    precondition(layout.restore(c, from: saved, in: paneArea))
    precondition(layout.activeTab?.id != home && layout.activeTab?.panes == [c])
    for pane in layout.panes { precondition(layout.close(pane)) }
    precondition(layout == PaneLayout())
}

private func checkFloatingPanes(_ saved: PaneLayout, _ a: UUID, _ b: UUID, _ c: UUID) {
    var layout = saved
    precondition(layout.toggleFloat(c, in: paneArea))
    precondition(layout.geometry(in: paneArea).frames[b]?.height == paneArea.height)
    let outside = CGRect(x: -100, y: -200, width: 40, height: 110)
    precondition(layout.setFloatingFrame(c, frame: outside, in: paneArea))
    precondition(layout.geometry(in: paneArea).frames[c] == CGRect(origin: paneArea.origin, size: PaneLayout.minimumSize))
    var smaller = layout
    let shallow = CGRect(x: 12, y: 32, width: 1_405, height: 240)
    precondition(smaller.toggleFloat(c, in: shallow))
    precondition(smaller.activeTab?.id == layout.activeTab?.id && smaller.activeTab?.floating[c] == nil)
    precondition(smaller.geometry(in: shallow).frames.count == 3)
    var tiny = layout
    let cramped = CGRect(x: 0, y: 32, width: 350, height: 240)
    precondition(tiny.toggleFloat(c, in: cramped) && tiny.activeTab?.panes == [c])
    precondition(layout.minimize(c) && layout.activePane != c && layout.geometry(in: paneArea).frames[c] == nil)
    precondition(layout.focus(c) && layout.geometry(in: paneArea).frames[c] != nil)
    precondition(layout.toggleFloat(c, in: paneArea) && layout == saved)
    precondition(layout.toggleFloat(c, in: paneArea) && layout.toggleFloat(b, in: paneArea))
    precondition(layout.focus(c) && layout.activeTab?.panes.last == c)
    precondition(layout.minimize(c))
    guard let data = try? JSONEncoder().encode(layout),
          let object = String(data: data, encoding: .utf8) else { preconditionFailure("배치 인코딩 실패") }
    let restored = try? JSONDecoder().decode(PaneLayout.self, from: data)
    precondition(restored == layout)
    let duplicate = object.replacingOccurrences(of: a.uuidString, with: b.uuidString)
    let damaged = try? JSONDecoder().decode(PaneLayout.self, from: Data(duplicate.utf8))
    precondition(damaged == nil)
    let floating = layout
    precondition(layout.close(a) && layout.isValid)
    precondition(layout.activeTab?.floating.count == 1)
    precondition(layout.restore(a, from: floating, in: paneArea))
    precondition(layout.activeTab?.floating == floating.activeTab?.floating)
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
