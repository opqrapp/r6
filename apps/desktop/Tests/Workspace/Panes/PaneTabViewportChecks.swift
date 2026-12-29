import Foundation

func checkPaneTabViewport() {
    precondition(PaneTabViewport.wheelDelta(x: -3, y: 0, shift: false) == 0)
    precondition(PaneTabViewport.wheelDelta(x: 0, y: -3, shift: false) == -3)
    precondition(PaneTabViewport.wheelDelta(x: -3, y: 0, shift: true) == -3)
    precondition(PaneTabViewport.wheelDelta(x: 0, y: 3, shift: true) == 3)
    precondition(PaneTabViewport.wheelDelta(x: 3, y: -1, shift: true) == 3)
    precondition(PaneTabViewport.wheelDelta(x: 1, y: -3, shift: true) == -3)
    precondition(PaneTabViewport.wheelDelta(x: 1, y: -1, shift: true) == 0)

    let ids = (0..<8).map { _ in UUID() }
    var group = PaneGroup(tab: ids[0])
    for tab in ids.dropFirst() { group.insert(tab, preview: false, at: group.tabs.count) }
    group.select(ids[1])
    var view = PaneTabViewport()
    view.layout(group, count: 4)
    precondition(view.visible == 0..<4 && !view.scroll(in: group, forward: false))
    for start in 1...4 {
        precondition(view.scroll(in: group, forward: true))
        view.layout(group, count: 4)
        precondition(view.visible == start..<(start + 4))
    }
    precondition(!view.scroll(in: group, forward: true) && group.active == ids[1])
    precondition(view.scroll(in: group, forward: false))
    view.layout(group, count: 4, revealSelection: true)
    precondition(view.visible == 1..<5)

    // Selecting a visible tab shouldn't shift it under the pointer.
    group.select(ids[4])
    view.layout(group, count: 4)
    precondition(view.visible == 1..<5)
    view.layout(group, count: 2)
    precondition(view.visible == 3..<5)
    group.select(ids[7])
    view.layout(group, count: 2)
    precondition(view.visible == 6..<8)
    precondition(view.scroll(in: group, forward: false))
    group.remove(ids[0])
    view.layout(group, count: 2)
    precondition(view.visible == 4..<6 && group.tabs[view.visible.lowerBound].id == ids[5])

    // Fitting all tabs clears the wheel position, so narrowing follows the selection again.
    view.layout(group, count: 7)
    precondition(view.visible == 0..<7)
    precondition(!view.scroll(in: group, forward: false) && !view.scroll(in: group, forward: true))
    view.layout(group, count: 1)
    precondition(view.visible == 6..<7)
    print("탭 휠·Shift+휠 이동·끝 경계·선택 복귀·폭 변경 통과")
}
