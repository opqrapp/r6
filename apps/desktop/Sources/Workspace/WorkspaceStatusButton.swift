import AppKit

/// Save and sync activity use the same quiet indicator. Only errors need a visible title.
final class WorkspaceStatusButton: WorkspaceButton {
    enum Activity { case save, sync }
    static let iconConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)

    private static let iconWidth: CGFloat = 25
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
        // Leave both warning icons clickable when their labels compete for space.
        widthAnchor.constraint(greaterThanOrEqualToConstant: Self.iconWidth).isActive = true
    }

    required init?(coder: NSCoder) { nil }

    // Keep the button inside the footer even when the symbol has optical insets.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

    override var intrinsicContentSize: NSSize {
        let width = imagePosition == .imageOnly ? Self.iconWidth : super.intrinsicContentSize.width + 8
        return NSSize(width: width, height: 22)
    }

    func show(_ text: String, symbol: String, for subject: AnyObject, name: String,
              help: String, warning: NSColor? = nil, enabled: Bool = true) {
        let reset = self.subject !== subject || warning != nil || !enabled
        if reset { lastEvent = nil }
        if reset || (activity == .sync && title != text) {
            resetTint?.cancel()
            resetTint = nil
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
        guard isEnabled, imagePosition == .imageOnly else { return }
        // Keep extending the quiet interval while a burst of changes is still arriving.
        let previous = lastEvent
        lastEvent = now
        if let previous, now - previous < .milliseconds(1500) { return }

        contentTintColor = activity == .save ? .controlAccentColor : .systemBlue
        resetTint?.cancel()
        resetTint = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.contentTintColor = .secondaryLabelColor
            self?.resetTint = nil
        }
    }
}
