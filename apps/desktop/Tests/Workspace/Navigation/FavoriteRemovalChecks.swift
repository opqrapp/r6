import AppKit

@MainActor
func checkFavoriteRemoval(_ controller: WorkspaceWindow, other: SidebarTarget) {
    let list = controller.panel.list
    let original = list.items[0].target
    controller.togglePin(other)
    precondition(list.items.map(\.target) == [original, other])
    list.select(0)
    let rect = list.rect(ofRow: 1)
    let point = list.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
    let number = list.window!.windowNumber
    let click = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                   windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    let menu = list.menu(for: click)!
    let index = menu.indexOfItem(withTitle: "삭제")
    precondition(index >= 0)
    menu.performActionForItem(at: index)
    precondition(controller.navigation.pins == [original] && list.selectedRow == 0)
    menu.performActionForItem(at: index)
    precondition(controller.navigation.pins == [original])

    let row = list.rowView(atRow: 0, makeIfNecessary: true)!
    let cell = list.view(atColumn: 0, row: 0, makeIfNecessary: true) as! NavigationCell
    let button = cell.removeButton
    func event(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: number,
                               context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
    }
    row.mouseExited(with: event(.mouseExited))
    precondition(button.isHidden == !NSWorkspace.shared.isVoiceOverEnabled)
    row.mouseEntered(with: event(.mouseEntered))
    row.layoutSubtreeIfNeeded()
    precondition(!button.isHidden && button.toolTip == "즐겨찾기에서 삭제")
    precondition(button.frame.midX > cell.bounds.midX && cell.bounds.contains(button.frame))
    button.performClick(nil)
    precondition(controller.navigation.pins.isEmpty && controller.currentTarget == original)
}
