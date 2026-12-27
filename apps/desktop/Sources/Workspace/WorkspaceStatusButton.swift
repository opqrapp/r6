import AppKit

/// Save and sync activity use the same quiet indicator. Only errors need a visible title.
final class WorkspaceStatusButton: WorkspaceButton {
    enum Activity { case save, sync }
    static let iconConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)

    private let activity: Activity
    private var lastEvent: ContinuousClock.Instant?
    private var resetTint: Task<Void, Never>?
    private weak var subject: AnyObject?

    init(_ activity: Activity) {
        self.activity = activity
        super.init(frame: .zero)
        isBordered = false
        symbolConfiguration = Self.iconConfiguration
        font = .r6Font(ofSize: NSFont.smallSystemFontSize, weight: .medium)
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
        let reset = self.subject !== subject || warning != nil || !enabled
        if reset { lastEvent = nil }
        if reset || (activity == .sync && title != text) {
            resetTint?.cancel()
            resetTint = nil
            layer?.removeAnimation(forKey: "activity")
        }
        self.subject = subject
        title = text
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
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

        let flash: CABasicAnimation
        let duration = 0.32
        switch activity {
        case .save:
            contentTintColor = .controlAccentColor
            flash = CABasicAnimation(keyPath: "backgroundColor")
            flash.fromValue = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
            flash.toValue = NSColor.clear.cgColor
            flash.duration = duration
        case .sync:
            contentTintColor = .systemBlue
            flash = CABasicAnimation(keyPath: "opacity")
            flash.fromValue = 0.5
            flash.toValue = 1
            flash.duration = duration / 2
            flash.autoreverses = true
            flash.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        }
        layer?.add(flash, forKey: "activity")
        resetTint?.cancel()
        resetTint = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            self?.contentTintColor = .secondaryLabelColor
            self?.resetTint = nil
        }
    }
}
