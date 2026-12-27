import AppKit

enum PaneAction {
    case activate(UUID)
    case ancestor(UUID, SidebarTarget)
    case favorite(UUID, SidebarTarget)
    case newTab
    case selectTab(UUID)
    case nextTab(Bool)
    case closeTab(UUID)
    case close(UUID)
    case reopen
    case split(UUID, PaneDirection)
    case document(String, UUID, PaneDirection?)
    case move(UUID, UUID, PaneDirection?)
    case moveTab(UUID, UUID, Int?)
    case splitTab(UUID, UUID, PaneDirection)
    case reorder(UUID, Int)
    case zoom(UUID)
    case balance
    case back
    case forward
    case focus(PaneDirection)
    case shift(PaneDirection)
}
