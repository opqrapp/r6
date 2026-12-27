import AppKit

final class ExplorerSettings: NSView {
    private weak var owner: WorkspaceWindow?
    let explorer = NSSegmentedControl()
    let favorites = NSSegmentedControl()

    override var isFlipped: Bool { true }

    init(owner: WorkspaceWindow) {
        self.owner = owner
        super.init(frame: NSRect(x: 0, y: 0, width: 260, height: 66))
        addRow(.pins, control: explorer, y: 0, owner: owner)
        addRow(.favorites, control: favorites, y: 38, owner: owner)
    }

    required init?(coder: NSCoder) { nil }

    private func addRow(_ mode: SidebarMode, control: NSSegmentedControl, y: CGFloat, owner: WorkspaceWindow) {
        let label = NSTextField.r6Label(mode.sidebarTitle)
        label.frame = NSRect(x: 0, y: y + 5, width: 78, height: 18)
        addSubview(label)

        control.segmentCount = 2
        control.setLabel(SidebarSide.left.sidebarTitle, forSegment: 0)
        control.setLabel(SidebarSide.right.sidebarTitle, forSegment: 1)
        control.trackingMode = .selectOne
        control.font = .r6Font()
        control.segmentDistribution = .fillEqually
        control.setAccessibilityLabel(mode.sidebarTitle + " 위치")
        control.selectedSegment = owner.sidebarLayout.side(of: mode) == .left ? 0 : 1
        control.target = self
        control.action = #selector(move(_:))
        control.frame = NSRect(x: 84, y: y, width: 176, height: 28)
        addSubview(control)
    }

    @objc private func move(_ control: NSSegmentedControl) {
        guard let owner, owner.isPanelVisible(.settings) else { return }
        let mode: SidebarMode = control === explorer ? .pins : .favorites
        let side: SidebarSide = control.selectedSegment == 0 ? .left : .right
        guard owner.sidebarLayout.side(of: mode) != side else { return }
        let icons = owner.sidebarLayout.icons(side)
        owner.movePanel(mode, to: .icons(side, index: icons.count))
        control.selectedSegment = owner.sidebarLayout.side(of: mode) == .left ? 0 : 1
    }
}
