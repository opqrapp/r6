import AppKit

/// Each window reflects the same update. Only an explicit action opens its popover.
final class WorkspaceUpdateButton: WorkspaceButton, NSPopoverDelegate {
    private let session: UpdateSession
    let popover = NSPopover()
    private var displayedPhase = UpdateSession.Phase.idle

    init(session: UpdateSession = AppUpdates.shared.session) {
        self.session = session
        super.init(frame: .zero)
        isBordered = false
        imageHugsTitle = true
        symbolConfiguration = WorkspaceStatusButton.iconConfiguration
        font = .r6Font(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        // Compress this caption before the notice or a save/sync warning.
        setContentCompressionResistancePriority(.init(rawValue: 240), for: .horizontal)
        widthAnchor.constraint(greaterThanOrEqualToConstant: 25).isActive = true
        target = self
        action = #selector(toggle)
        popover.animates = false
        popover.behavior = .transient
        popover.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: UpdateSession.changed, object: session)
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override var intrinsicContentSize: NSSize { NSSize(width: 92, height: 22) }

    override func layout() {
        let compact = bounds.width < 30 + attributedTitle.size().width
        let position: NSControl.ImagePosition = compact ? .imageOnly : .imageLeading
        if imagePosition != position { imagePosition = position }
        super.layout()
    }

    @objc private func refresh() {
        let phase = session.phase
        let changed = phase != displayedPhase
        displayedPhase = phase
        isHidden = phase == .idle
        if isHidden {
            if popover.isShown { popover.close() }
            return
        }
        isEnabled = phase != .restarting
        let caption = switch phase {
        case .idle: ""
        case .available: "업데이트"
        case .checking: "확인 중"
        case .downloading: session.percentLabel ?? "다운로드 중"
        case .preparing: "설치 준비 중"
        case .downloaded: "설치 준비"
        case .ready, .scheduled, .blocked: "재시작 대기"
        case .restarting: "다시 시작 중"
        case .failed: "업데이트 실패"
        }
        if changed || title != caption {
            title = caption
            if phase == .downloading, let progress = session.progress {
                image = Self.ring(progress)
            } else {
                image = NSImage(systemSymbolName: phase.updateSymbol, accessibilityDescription: nil)
            }
            contentTintColor = phase.updateTint
            needsLayout = true
        }
        let name = phase == .downloading && session.progress != nil ? "업데이트 다운로드 · " + caption : caption
        toolTip = [name, session.versionLabel, session.message].filter { !$0.isEmpty }.joined(separator: "\n")
        setAccessibilityLabel(toolTip)
        setAccessibilityHelp("업데이트 세부 정보 열기")
    }

    private static func ring(_ fraction: Double) -> NSImage {
        assert((0...1).contains(fraction))
        let icon = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.black.withAlphaComponent(0.2).setStroke()
            let base = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
            base.lineWidth = 2
            base.stroke()
            guard fraction > 0 else { return true }
            NSColor.black.setStroke()
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: rect.midX, y: rect.midY), radius: 6.5,
                          startAngle: 90, endAngle: 90 - 360 * fraction, clockwise: true)
            arc.lineWidth = 2
            arc.stroke()
            return true
        }
        icon.isTemplate = true
        return icon
    }

    @objc private func toggle() {
        if popover.isShown { popover.performClose(self) }
        else { present() }
    }

    @discardableResult
    func present() -> Bool {
        if popover.isShown { return true }
        refresh()
        guard !isHidden, isEnabled, let window, window.isVisible else { return false }
        window.contentView?.layoutSubtreeIfNeeded()
        guard !visibleRect.isEmpty else { return false }

        // Focus lives in the popover's own window. Don't overwrite the editor's
        // selection on Escape, or the new insertion point after an outside click.
        let content = UpdatePopoverContent(session: session)
        content.onDismiss = { [weak self] in self?.popover.close() }
        popover.contentViewController = content
        popover.contentSize = content.view.frame.size
        popover.show(relativeTo: bounds, of: self, preferredEdge: isFlipped ? .minY : .maxY)
        setAccessibilityExpanded(popover.isShown)
        return popover.isShown
    }

    func popoverDidClose(_ notification: Notification) {
        setAccessibilityExpanded(false)
        popover.contentViewController = nil
    }
}

extension UpdateSession.Phase {
    var updateSymbol: String {
        switch self {
        case .idle, .available, .downloading: "arrow.down.circle"
        case .downloaded: "checkmark.circle"
        case .ready, .scheduled, .restarting: "arrow.counterclockwise.circle"
        case .failed, .blocked: "exclamationmark.circle"
        case .checking, .preparing: "clock"
        }
    }

    var updateTint: NSColor {
        self == .failed || self == .blocked ? .systemRed : .controlAccentColor
    }
}

extension UpdateSession {
    var percentLabel: String? {
        progress.map { $0.formatted(.percent.precision(.fractionLength(0)).rounded(rule: .down)) }
    }
}
