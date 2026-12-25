import AppKit
import UniformTypeIdentifiers

final class SidebarCell: NSTableCellView {
    static let key = NSUserInterfaceItemIdentifier("WorkspaceSidebarCell")

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 180, height: 26))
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
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        imageView?.frame = NSRect(x: 0, y: bounds.midY - 9, width: 18, height: 18)
        textField?.frame = NSRect(x: 24, y: bounds.midY - 9, width: max(0, bounds.width - 26), height: 18)
    }

    func show(_ entry: WorkspaceEntry, current: Bool) {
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
        textField?.font = .systemFont(ofSize: 13, weight: current ? .semibold : .regular)
        toolTip = entry.name
        setAccessibilityLabel(current ? "\(entry.name), 현재 문서" : entry.name)
    }
}
