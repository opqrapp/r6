import AppKit

final class ExplorerSettings: NSView {
    private let explorer: ExplorerPanes
    let top: NSSegmentedControl
    let workspace = WorkspaceButton(checkboxWithTitle: "워크스페이스 펼치기", target: nil, action: nil)
    let pins = WorkspaceButton(checkboxWithTitle: "즐겨찾기 펼치기", target: nil, action: nil)

    override var isFlipped: Bool { true }

    init(explorer: ExplorerPanes) {
        self.explorer = explorer
        top = NSSegmentedControl(labels: [explorer.treeHeader.title, explorer.pinHeader.title],
                                 trackingMode: .selectOne, target: nil, action: nil)
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 96))

        let label = NSTextField.r6Label("위쪽 영역")
        label.frame = NSRect(x: 0, y: 5, width: 70, height: 18)
        addSubview(label)
        top.font = .r6Font()
        top.segmentDistribution = .fillEqually
        top.setAccessibilityLabel(label.stringValue)
        top.selectedSegment = explorer.pinHeader.isFirst ? 1 : 0
        top.target = self
        top.action = #selector(changeOrder)
        top.frame = NSRect(x: 74, y: 0, width: 206, height: 28)
        addSubview(top)

        let separator = NSBox()
        separator.boxType = .separator
        separator.frame = NSRect(x: 0, y: 38, width: bounds.width, height: 1)
        addSubview(separator)
        for button in [workspace, pins] {
            let header = button === workspace ? explorer.treeHeader : explorer.pinHeader
            button.font = .r6Font()
            button.state = header.expanded ? .on : .off
            button.target = self
            button.action = #selector(changeExpansion(_:))
            button.frame = NSRect(x: 0, y: button === workspace ? 47 : 74, width: bounds.width, height: 22)
            addSubview(button)
        }
    }

    required init?(coder: NSCoder) { nil }

    @objc private func changeOrder() {
        explorer.setPinsFirst(top.selectedSegment == 1)
    }

    @objc private func changeExpansion(_ button: NSButton) {
        let header = button === workspace ? explorer.treeHeader : explorer.pinHeader
        explorer.setOpen(header, button.state == .on)
    }
}
