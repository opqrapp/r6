import AppKit

/// Retain AppKit scrolling, including responsive scrolling and native knob tracking.
class AppScrollView: NSScrollView {
    private var systemScrollbars = AppSettings.useSystemScrollbars
    private var origin = NSPoint.zero
    private var previous = NSPoint.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        if !systemScrollbars { scrollerStyle = .overlay }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(settingsChanged), name: AppSettings.changed, object: nil)
        center.addObserver(self, selector: #selector(preferenceChanged),
                           name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(startScroll), name: NSScrollView.willStartLiveScrollNotification,
                           object: self)
        center.addObserver(self, selector: #selector(didScroll), name: NSScrollView.didLiveScrollNotification,
                           object: self)
        contentView.postsBoundsChangedNotifications = true
        center.addObserver(self, selector: #selector(recordOrigin), name: NSView.boundsDidChangeNotification,
                           object: contentView)
    }

    required init?(coder: NSCoder) { nil }

    override var hasVerticalScroller: Bool {
        didSet {
            if hasVerticalScroller && !(verticalScroller is AppScroller) {
                verticalScroller = AppScroller(vertical: true)
            }
            if !hasVerticalScroller { verticalBar?.dismiss() }
        }
    }

    override var hasHorizontalScroller: Bool {
        didSet {
            if hasHorizontalScroller && !(horizontalScroller is AppScroller) {
                horizontalScroller = AppScroller(vertical: false)
            }
            if !hasHorizontalScroller { horizontalBar?.dismiss() }
        }
    }

    private var verticalBar: AppScroller? { verticalScroller as? AppScroller }
    private var horizontalBar: AppScroller? { horizontalScroller as? AppScroller }

    @objc private func settingsChanged() {
        guard systemScrollbars != AppSettings.useSystemScrollbars else { return }
        systemScrollbars = AppSettings.useSystemScrollbars
        verticalBar?.dismiss()
        horizontalBar?.dismiss()
        scrollerStyle = systemScrollbars ? NSScroller.preferredScrollerStyle : .overlay
        verticalScroller?.needsDisplay = true
        horizontalScroller?.needsDisplay = true
    }

    @objc private func preferenceChanged() {
        // AppKit updates every existing scroll view as pointing devices change.
        DispatchQueue.main.async { [weak self] in
            guard let self, !systemScrollbars, scrollerStyle != .overlay else { return }
            scrollerStyle = .overlay
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        verticalBar?.dismiss()
        horizontalBar?.dismiss()
        super.viewWillMove(toWindow: newWindow)
    }

    override func layout() {
        super.layout()
        verticalBar?.positionThumb()
        horizontalBar?.positionThumb()
    }

    @objc private func startScroll() {
        origin = contentView.bounds.origin
        previous = origin
    }

    // Track automatic moves too, but only reveal the axes of a user-initiated scroll.
    @objc private func recordOrigin() {
        let current = contentView.bounds.origin
        guard current != origin else { return }
        previous = origin
        origin = current
        // Page commands can move the clip without generating live-scroll notifications.
        guard let event = window?.currentEvent, event.type == .keyDown,
              let responder = window?.firstResponder as? NSView, responder.enclosingScrollView === self else { return }
        switch event.specialKey {
        case .pageUp, .pageDown, .home, .end: revealScrollbars(from: previous)
        default: break
        }
    }

    @objc private func didScroll() {
        // A wheel may send only didLiveScroll, without a start or end notification.
        recordOrigin()
        revealScrollbars(from: previous)
        previous = origin
    }

    func revealScrollbars(from start: NSPoint) {
        guard !systemScrollbars, scrollerStyle == .overlay, window != nil else { return }
        let end = contentView.bounds.origin
        if start.y != end.y, hasVerticalScroller { verticalBar?.reveal(in: self) }
        if start.x != end.x, hasHorizontalScroller { horizontalBar?.reveal(in: self) }
    }
}
