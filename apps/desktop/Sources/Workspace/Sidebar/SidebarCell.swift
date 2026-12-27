import AppKit
import UniformTypeIdentifiers

final class SidebarCell: NSTableCellView {
    static let key = NSUserInterfaceItemIdentifier("WorkspaceSidebarCell")

    private let more = WorkspaceButton()
    var onMenu: ((NSButton) -> Void)?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 180, height: SidebarLayout.rowHeight))
        identifier = Self.key
        clipsToBounds = true
        let icon = NSImageView()
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        imageView = icon
        textField = label
        addSubview(icon)
        addSubview(label)
        more.title = ""
        more.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
        more.isBordered = false
        more.imagePosition = .imageOnly
        more.contentTintColor = .secondaryLabelColor
        more.target = self
        more.action = #selector(showMenu)
        more.isHidden = true
        addSubview(more)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let size = SidebarLayout.iconSize
        imageView?.frame = NSRect(x: 0, y: bounds.midY - size / 2, width: size, height: size)
        more.frame = NSRect(x: bounds.maxX - 23, y: bounds.midY - 11, width: 23, height: 22)
        let end = more.isHidden ? bounds.width : more.frame.minX
        let left = SidebarLayout.labelOffset
        textField?.frame = NSRect(x: left, y: bounds.midY - 9, width: max(0, end - left - 2), height: 18)
    }

    @objc private func showMenu() { onMenu?(more) }

    func showOrganization(_ organization: SidebarOrganization) {
        showHeader(organization.title, symbol: organization.personal ? "person" : "building.2")
        toolTip = organization.title
        setAccessibilityLabel(organization.title + ", 조직")
    }

    func showHeader(_ title: String, symbol: String) {
        more.isHidden = true
        onMenu = nil
        imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        imageView?.contentTintColor = .secondaryLabelColor
        textField?.stringValue = title
        textField?.font = .systemFont(ofSize: 13, weight: .semibold)
        textField?.textColor = .labelColor
        textField?.lineBreakMode = .byTruncatingMiddle
        needsLayout = true
    }

    func showSpace(_ space: SidebarSpace, name: String, current: Bool, offline: Bool) {
        let access = space.choice?.remote?.access ?? space.choice?.copy?.access
        let shared = access?.isDirectShare == true
        let symbol = shared ? "person.2" : (current ? "square.3.layers.3d.top.filled" : "square.3.layers.3d")
        imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        imageView?.contentTintColor = current ? .controlAccentColor : .secondaryLabelColor
        var details = [name]
        if shared, let access {
            details.append(access.documentID == nil ? "공유받은 워크스페이스" : "공유받은 문서")
            details.append(access.role.title)
        } else if access?.inherited == true {
            details.append("조직 멤버 · 편집 가능")
        }
        if current { details.append("현재 워크스페이스") }
        if space.choice?.isDefault == true { details.append("기본") }
        if let choice = space.choice, choice.remote == nil, choice.copy?.remoteID == nil { details.append("등록 대기") }
        if offline { details.append("오프라인") }
        textField?.stringValue = name
        textField?.lineBreakMode = .byTruncatingTail
        textField?.font = .systemFont(ofSize: 13, weight: current ? .bold : .semibold)
        textField?.textColor = .labelColor
        toolTip = details.joined(separator: " · ")
        setAccessibilityLabel(toolTip)
        more.isHidden = false
        more.toolTip = name + " 작업"
        more.setAccessibilityLabel(more.toolTip)
        needsLayout = true
    }

    func showNotice(_ notice: SidebarNotice) {
        more.isHidden = true
        onMenu = nil
        imageView?.image = nil
        textField?.stringValue = notice.text
        textField?.lineBreakMode = .byTruncatingTail
        textField?.textColor = notice.failed ? .systemRed : .secondaryLabelColor
        textField?.font = .systemFont(ofSize: 12)
        toolTip = notice.text
        setAccessibilityLabel(notice.text)
        needsLayout = true
    }

    func show(_ entry: WorkspaceEntry, current: Bool) {
        more.isHidden = true
        onMenu = nil
        textField?.textColor = .labelColor
        needsLayout = true
        let symbol: String
        switch entry.kind {
        case .folder: symbol = "folder"
        case .document: symbol = current ? "doc.text.fill" : "doc.text"
        case .file:
            let type = UTType(filenameExtension: (entry.name as NSString).pathExtension)
            if type?.conforms(to: .image) == true { symbol = "photo" }
            else if type?.conforms(to: .audio) == true { symbol = "waveform" }
            else { symbol = "doc" }
        }
        imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        imageView?.contentTintColor = current || entry.kind == .folder ? .controlAccentColor : .secondaryLabelColor
        textField?.stringValue = entry.name
        textField?.lineBreakMode = .byTruncatingTail
        textField?.font = .systemFont(ofSize: 13, weight: current ? .semibold : .regular)
        toolTip = entry.name
        setAccessibilityLabel(current ? "\(entry.name), 현재 문서" : entry.name)
    }
}
