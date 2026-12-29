import AppKit
import UniformTypeIdentifiers

class SidebarCell: NSTableCellView {
    static let key = NSUserInterfaceItemIdentifier("WorkspaceSidebarCell")

    // All rows use the same small set of symbols, configured once for their shared size.
    private static var icons: [String: NSImage] = [:]

    private static func icon(_ symbol: String) -> NSImage? {
        if let existing = icons[symbol] { return existing }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        icons[symbol] = image
        return image
    }

    private let more = WorkspaceButton()
    private var onMenu: ((NSButton) -> Void)?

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
        more.image = Self.icon("ellipsis")
        more.isBordered = false
        more.imagePosition = .imageOnly
        more.contentTintColor = .padoSecondary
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

    func setMenu(_ action: ((NSButton) -> Void)?) {
        onMenu = action
        more.toolTip = action == nil ? nil : (textField?.stringValue ?? "") + " 작업"
        more.setAccessibilityLabel(more.toolTip)
        showActions(false)
    }

    func showActions(_ visible: Bool) {
        let hidden = onMenu == nil || (!visible && !NSWorkspace.shared.isVoiceOverEnabled)
        guard hidden != more.isHidden else { return }
        more.isHidden = hidden
        needsLayout = true
    }

    @objc private func showMenu() { onMenu?(more) }

    private func showCutAppearance(_ cut: Bool) {
        let opacity: CGFloat = cut ? 0.5 : 1
        imageView?.alphaValue = opacity
        textField?.alphaValue = opacity
    }

    func showOrganization(_ title: String, personal: Bool) {
        showLabel(title, symbol: personal ? "person" : "building.2")
        setAccessibilityLabel(title + ", 조직")
    }

    func showLabel(_ title: String, symbol: String) {
        showCutAppearance(false)
        imageView?.image = Self.icon(symbol)
        imageView?.contentTintColor = .padoSecondary
        textField?.stringValue = title
        textField?.font = .r6Font(ofSize: 13)
        textField?.textColor = .padoInk
        textField?.lineBreakMode = .byTruncatingMiddle
        toolTip = title
        setAccessibilityLabel(title)
        needsLayout = true
    }

    func showSpace(_ space: SidebarSpace, name: String, current: Bool, offline: Bool) {
        showCutAppearance(false)
        let access = space.choice?.remote?.access ?? space.choice?.copy?.access
        let shared = access?.isDirectShare == true
        let symbol = shared ? "person.2" : (current ? "square.3.layers.3d.top.filled" : "square.3.layers.3d")
        imageView?.image = Self.icon(symbol)
        imageView?.contentTintColor = current ? .padoInk : .padoSecondary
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
        textField?.font = .r6Font(ofSize: 13)
        textField?.textColor = .padoInk
        toolTip = details.joined(separator: " · ")
        setAccessibilityLabel(toolTip)
        needsLayout = true
    }

    func showNotice(_ notice: SidebarNotice) {
        showCutAppearance(false)
        imageView?.image = nil
        textField?.stringValue = notice.text
        textField?.lineBreakMode = .byTruncatingTail
        textField?.textColor = notice.failed ? .systemRed : .padoSecondary
        textField?.font = .r6Font(ofSize: 12)
        toolTip = notice.text
        setAccessibilityLabel(notice.text)
        needsLayout = true
    }

    func show(_ entry: WorkspaceEntry, current: Bool, cut: Bool) {
        showCutAppearance(cut)
        textField?.textColor = .padoInk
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
        imageView?.image = entry.isDraft && entry.kind == .document ? PrivateTabIcon.image : Self.icon(symbol)
        imageView?.contentTintColor = current ? .padoInk : .padoSecondary
        textField?.stringValue = entry.name
        textField?.lineBreakMode = .byTruncatingTail
        textField?.font = .r6Font(ofSize: 13, weight: current ? .semibold : .regular)
        let help = entry.kind == .document ? PrivateTabIcon.help(for: entry.visibility) : nil
        let label = [entry.name, help, cut ? "이동 대기" : nil].compactMap { $0 }.joined(separator: " · ")
        toolTip = label
        setAccessibilityLabel(current ? "\(label), 현재 문서" : label)
    }
}
