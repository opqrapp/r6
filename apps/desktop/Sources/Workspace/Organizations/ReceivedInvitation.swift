import AppKit

// One entry per authenticated invitation, above the organizations the user has already joined.
final class ReceivedInvitation: NSView {
    let invitation: OrganizationInvitation
    private weak var sidebar: OrganizationSidebar?
    private let title = NSTextField(labelWithString: "")
    private let sender = NSTextField(labelWithString: "")
    private let note: NSScrollView?
    private let detail = NSTextField(wrappingLabelWithString: "")
    let join = NSButton(title: "참여", target: nil, action: nil)
    let decline = NSButton(title: "거절", target: nil, action: nil)

    override var isFlipped: Bool { true }

    init(_ invitation: OrganizationInvitation, sidebar: OrganizationSidebar) {
        self.invitation = invitation
        self.sidebar = sidebar
        note = invitation.message.flatMap { $0.isEmpty ? nil : Self.makeNote($0) }
        super.init(frame: .zero)
        title.stringValue = invitation.organizationName + " · 조직 초대"
        title.font = .r6Font(ofSize: 13, weight: .semibold)
        sender.stringValue = invitation.inviterEmail + "님의 초대"
        for label in [title, sender] {
            label.lineBreakMode = .byTruncatingMiddle
            label.toolTip = label.stringValue
        }
        detail.stringValue = "참여하면 모든 문서를 편집하고 과거 기록을 볼 수 있습니다."
        if invitation.replacesShares {
            detail.stringValue += " 기존 개별 공유는 조직 권한으로 바뀌며 탈퇴해도 복구되지 않습니다."
        }
        for label in [sender, detail] {
            label.font = .r6Font(ofSize: 12)
            label.textColor = .secondaryLabelColor
        }
        for button in [join, decline] {
            button.target = self
            button.bezelStyle = .rounded
            button.font = .r6Font(ofSize: 12)
            button.setAccessibilityLabel("\(invitation.organizationName) 초대 " + button.title)
        }
        join.action = #selector(accept)
        decline.action = #selector(reject)
        setEnabled(sidebar.create.isEnabled)
        for view in [title, sender, detail, join, decline] { addSubview(view) }
        if let note { addSubview(note) }
    }

    required init?(coder: NSCoder) { nil }

    // Keep the permissions and action buttons within reach even for a note with many line breaks.
    private static func makeNote(_ message: String) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .noBorder
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 6
        scroll.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
        let text = scroll.documentView as! NSTextView
        text.drawsBackground = false
        text.isEditable = false
        text.isRichText = false
        text.font = .r6Font(ofSize: 12)
        text.textContainerInset = NSSize(width: 3, height: 6)
        text.string = message
        text.setAccessibilityLabel("초대 메시지")
        return scroll
    }

    private func noteHeight(_ width: CGFloat) -> CGFloat {
        guard let text = note?.documentView as? NSTextView, let font = text.font else { return 0 }
        let size = NSSize(width: max(1, width - 16), height: 100)
        let box = (text.string as NSString).boundingRect(with: size, options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                       attributes: [.font: font])
        return min(100, ceil(box.height) + 16) + 6
    }

    func setEnabled(_ enabled: Bool) {
        join.isEnabled = enabled
        decline.isEnabled = enabled
    }

    private func detailHeight(_ width: CGFloat) -> CGFloat {
        let box = NSRect(x: 0, y: 0, width: max(1, width), height: .greatestFiniteMagnitude)
        return ceil(detail.cell?.cellSize(forBounds: box).height ?? 16)
    }

    func height(in tree: NSOutlineView) -> CGFloat {
        let width = tree.bounds.width - SidebarLayout.leading - 6
        return 82 + noteHeight(width) + detailHeight(width)
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        title.frame = NSRect(x: 0, y: 5, width: width, height: 18)
        sender.frame = NSRect(x: 0, y: 24, width: width, height: 16)
        let extra = noteHeight(width)
        note?.frame = NSRect(x: 0, y: 43, width: width, height: max(0, extra - 6))
        detail.frame = NSRect(x: 0, y: 43 + extra, width: width, height: detailHeight(width))
        let button = min(60, max(1, (width - 6) / 2))
        join.frame = NSRect(x: 0, y: detail.frame.maxY + 4, width: button, height: 28)
        decline.frame = NSRect(x: button + 6, y: join.frame.minY, width: button, height: 28)
    }

    private func respond(_ change: OrganizationChange) {
        guard let sidebar, sidebar.received.contains(self), sidebar.create.isEnabled,
              sidebar.panel?.controller?.isPanelVisible(.organizations) == true,
              let library = sidebar.panel?.explorerLibrary, !library.offline,
              library.invitations.contains(invitation) else { return }
        sidebar.panel?.onExplorerAction?(.manage(change))
    }

    @objc private func accept() {
        respond(.accept(invitation))
    }

    @objc private func reject() {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "‘\(invitation.organizationName)’의 초대를 거절할까요?"
        alert.informativeText = "\(invitation.inviterEmail)님의 초대가 삭제됩니다. 다시 참여하려면 새 초대가 필요합니다."
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "거절").hasDestructiveAction = true
        // The explorer accepts an action only after its confirmation sheet has detached.
        Task { @MainActor [weak self] in
            guard window.isVisible, window.attachedSheet == nil,
                  await alert.beginSheetModal(for: window) == .alertSecondButtonReturn,
                  let self else { return }
            respond(.decline(invitation))
        }
    }
}
