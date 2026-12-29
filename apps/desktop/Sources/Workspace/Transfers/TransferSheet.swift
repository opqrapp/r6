import AppKit

private final class TransferPanel: NSPanel {
    override func cancelOperation(_ sender: Any?) {
        sheetParent?.endSheet(self)
    }
}

/// All rows are review-only. Including a reference changes the proposed selection,
/// never the contents of either workspace.
@MainActor
final class TransferSheet: NSObject {
    enum Decision {
        case cancel, confirm, include(WorkspaceEntry), exclude(String)
    }

    struct Line {
        let name: String
        let symbol: String
        var button: String?
        var action: Decision?
        var warning = false
    }

    private let panel = TransferPanel(contentRect: .zero, styleMask: [.titled, .fullSizeContentView],
                                      backing: .buffered, defer: false)
    private let content = NSView()
    private var actions = [Decision]()
    private var decision = Decision.cancel

    init(title: String, detail: String, lines: [Line], button: String?, cancel: String = "취소",
         dismiss: Decision = .cancel) {
        super.init()
        decision = dismiss
        panel.title = title
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.contentView = content
        let width: CGFloat = 428
        let listWidth = width - 40
        let body = NSView()
        let heights: [CGFloat] = lines.map { $0.warning ? 32 : 29 }
        let total = heights.reduce(0, +)
        let height = min(232, total)
        let header = label(title, size: 15)
        header.font = .systemFont(ofSize: 15, weight: .semibold)
        header.lineBreakMode = .byTruncatingMiddle
        let info = NSTextField(wrappingLabelWithString: detail)
        info.textColor = .secondaryLabelColor
        info.font = .r6Font(ofSize: 13)
        info.preferredMaxLayoutWidth = listWidth - 26
        let infoHeight = min(78, max(20, info.fittingSize.height))
        let top = height + 88
        panel.setContentSize(NSSize(width: width, height: top + infoHeight + 42))
        add(icon("folder", color: .controlAccentColor), x: 20, y: top + infoHeight, width: 19, height: 21)
        add(header, x: 46, y: top + infoHeight, width: listWidth - 26, height: 22)
        add(info, x: 46, y: top - 2, width: listWidth - 26, height: infoHeight)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = total > height
        scroll.autohidesScrollers = true
        add(scroll, x: 20, y: 72, width: listWidth, height: height)
        let innerWidth = listWidth - (scroll.hasVerticalScroller ? 16 : 0)
        body.frame.size = NSSize(width: innerWidth, height: total)
        var y = total
        for (line, rowHeight) in zip(lines, heights) {
            y -= rowHeight
            addRow(line, to: body, width: innerWidth, y: y, height: rowHeight)
        }
        scroll.documentView = body
        body.scroll(NSPoint(x: 0, y: max(0, total - height)))
        for position in [64, height + 79] {
            let divider = NSBox()
            divider.boxType = .separator
            add(divider, x: 20, y: position, width: listWidth, height: 1)
        }
        var right = width - 18
        if let button {
            let accept = control(button, .confirm)
            accept.keyEquivalent = "\r"
            right = place(accept, before: right) - 6
        }
        let stop = control(cancel, .cancel)
        if case .cancel = dismiss { stop.keyEquivalent = "\u{1b}" }
        _ = place(stop, before: right)
        if case .cancel = dismiss { panel.initialFirstResponder = stop }
    }

    func present(on window: NSWindow) async -> Decision {
        guard window.attachedSheet == nil else { return decision }
        return await withCheckedContinuation { continuation in
            window.beginSheet(panel) { [self] _ in continuation.resume(returning: decision) }
        }
    }

    private func addRow(_ line: Line, to body: NSView, width: CGFloat, y: CGFloat, height: CGFloat) {
        let offset: CGFloat = line.warning ? 25 : 0
        let iconColor: NSColor = line.warning ? .systemOrange : .secondaryLabelColor
        let image = icon(line.symbol, color: iconColor)
        if line.warning { image.setAccessibilityLabel("경고") }
        image.frame = NSRect(x: offset, y: y + (height - 16) / 2, width: 16, height: 16)
        body.addSubview(image)
        var right = width
        if let action = line.action, let title = line.button {
            let b = control(title, action)
            b.isBordered = false
            b.contentTintColor = .linkColor
            b.sizeToFit()
            right -= b.frame.width + 10
            b.frame = NSRect(x: right, y: y, width: b.frame.width + 10, height: height)
            body.addSubview(b)
        }
        let text = label(line.name, size: line.warning ? 12 : 13)
        text.frame = NSRect(x: offset + 23, y: y + (height - 18) / 2, width: right - offset - 28, height: 18)
        if line.warning { text.textColor = .secondaryLabelColor }
        body.addSubview(text)
    }

    private func label(_ text: String, size: CGFloat) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .r6Font(ofSize: size)
        field.lineBreakMode = .byTruncatingMiddle
        field.toolTip = text
        return field
    }

    private func icon(_ name: String, color: NSColor) -> NSImageView {
        let image = NSImageView()
        image.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        image.contentTintColor = color
        return image
    }

    private func add(_ view: NSView, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        view.frame = NSRect(x: x, y: y, width: width, height: height)
        content.addSubview(view)
    }

    private func place(_ button: NSButton, before right: CGFloat) -> CGFloat {
        let width = max(76, button.fittingSize.width + 12)
        add(button, x: right - width, y: 15, width: width, height: 32)
        return right - width
    }

    private func control(_ title: String, _ value: Decision) -> NSButton {
        let button = WorkspaceButton(title, target: self, action: #selector(choose(_:)))
        button.tag = actions.count
        actions.append(value)
        return button
    }

    @objc private func choose(_ sender: NSButton) {
        guard actions.indices.contains(sender.tag), panel.sheetParent != nil else { return }
        decision = actions[sender.tag]
        panel.sheetParent?.endSheet(panel)
    }
}
