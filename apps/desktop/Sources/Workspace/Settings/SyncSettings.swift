import AppKit

final class SyncSettings: NSView {
    private weak var owner: WorkspaceWindow?
    private let name = NSTextField.r6Label("")
    private let status = NSTextField.r6Label("")
    private let help = NSTextField(wrappingLabelWithString: "")
    let toggle = WorkspaceButton("")
    let download = WorkspaceButton("서버판 따로 가져오기…")

    override var isFlipped: Bool { true }

    init(owner: WorkspaceWindow) {
        self.owner = owner
        super.init(frame: NSRect(x: 0, y: 0, width: 296, height: 128))
        name.font = .r6Font(ofSize: 13, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail
        name.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 18)
        status.frame = NSRect(x: 0, y: 25, width: bounds.width, height: 18)
        help.font = .r6Font(ofSize: 12)
        help.textColor = .secondaryLabelColor
        help.frame = NSRect(x: 0, y: 46, width: bounds.width, height: 46)
        help.maximumNumberOfLines = 3
        help.lineBreakMode = .byTruncatingTail
        toggle.frame = NSRect(x: -4, y: 98, width: 138, height: 30)
        toggle.target = self
        toggle.action = #selector(toggleSync)
        download.frame = NSRect(x: 134, y: 98, width: 166, height: 30)
        download.target = self
        download.action = #selector(downloadCopy)
        for item in [name, status, help, toggle, download] { addSubview(item) }
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    func refresh() {
        guard let owner else { return }
        let sync = owner.syncUI
        name.stringValue = owner.displayName
        name.toolTip = name.stringValue
        status.stringValue = sync.button.title
        help.stringValue = sync.button.accessibilityHelp() ?? ""
        help.toolTip = help.stringValue
        toggle.title = sync.paused ? "동기화 재개" : "동기화 일시 정지"
        toggle.isEnabled = sync.canConfigure
        download.isEnabled = sync.canConfigure
    }

    @objc private func toggleSync() {
        guard let owner, owner.syncUI.canConfigure else { return }
        owner.toggleSync(toggle)
        refresh()
    }

    @objc private func downloadCopy() {
        guard let owner, owner.syncUI.canConfigure, let binding = owner.syncUI.binding else { return }
        owner.panel.settings.dismissPopover()
        (NSApp.delegate as? WorkspaceApplication)?.downloadWorkspace(binding)
    }
}
