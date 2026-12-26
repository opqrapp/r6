import AppKit

enum PaneAction {
    case activate(UUID)
    case newTab
    case selectTab(UUID)
    case nextTab(Bool)
    case closeTab(UUID)
    case close(UUID)
    case reopen
    case split(UUID, PaneDirection)
    case document(String, UUID, PaneDirection?)
    case move(UUID, UUID, PaneDirection?)
    case send(UUID, UUID?)
    case reorder(UUID, Int)
    case zoom(UUID)
    case toggleFloat(UUID)
    case minimize(UUID)
    case balance
    case back
    case forward
    case focus(PaneDirection)
    case shift(PaneDirection)
}
