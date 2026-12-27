import AppKit

/// Save and sync activity use the same quiet indicator. Only errors need a visible title.
final class WorkspaceStatusButton: WorkspaceButton {
    private var lastEvent: ContinuousClock.Instant?
    private var resetTint: Task<Void, Never>?
    private weak var subject: AnyObject?

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        lineBreakMode = .byTruncatingTail
        wantsLayer = true
        layer?.cornerRadius = 4
    }

    required init?(coder: NSCoder) { nil }

    // Keep the pulse layer inside the footer even when the symbol has optical insets.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

    override var intrinsicContentSize: NSSize {
        let width = imagePosition == .imageOnly ? 25 : super.intrinsicContentSize.width + 8
        return NSSize(width: width, height: 22)
    }

    func show(_ text: String, symbol: String, for subject: AnyObject, name: String,
              help: String, warning: NSColor? = nil, enabled: Bool = true) {
        if self.subject !== subject || warning != nil || !enabled {
            resetTint?.cancel()
            resetTint = nil
            lastEvent = nil
            layer?.removeAnimation(forKey: "activity")
        }
        self.subject = subject
        title = text
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        imagePosition = warning == nil ? .imageOnly : .imageLeading
        isEnabled = enabled
        if resetTint == nil { contentTintColor = warning ?? .secondaryLabelColor }
        let label = name + " · " + text
        toolTip = label + "\n" + help
        setAccessibilityLabel(label)
        setAccessibilityHelp(help)
        invalidateIntrinsicContentSize()
    }

    func pulse(at now: ContinuousClock.Instant = .now) {
        guard isEnabled, imagePosition == .imageOnly, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            return
        }
        // Keep extending the quiet interval while a burst of changes is still arriving.
        let previous = lastEvent
        lastEvent = now
        if let previous, now - previous < .milliseconds(1500) { return }

        contentTintColor = .controlAccentColor
        let flash = CABasicAnimation(keyPath: "backgroundColor")
        flash.fromValue = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
        flash.toValue = NSColor.clear.cgColor
        flash.duration = 0.32
        layer?.add(flash, forKey: "activity")
        resetTint?.cancel()
        resetTint = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
            self?.contentTintColor = .secondaryLabelColor
            self?.resetTint = nil
        }
    }
}
