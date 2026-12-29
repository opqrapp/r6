import AppKit

/// Clip the slide to the shortcuts so the neighboring tools stay visible and clickable.
final class SelectionFormatRecents: NSView {
    var onSelect: ((RowStyle) -> Void)?

    private static let slideKey = "r6.recentRowSlide"
    private let buttons = (0..<2).map { SelectionFormatButton("recentSlot.\($0)", "") }
    private var displayed: [RowStyle] = []

    init() {
        super.init(frame: .zero)
        isHidden = true
        wantsLayer = true
        layer?.masksToBounds = true
        for (index, button) in buttons.enumerated() {
            button.wantsLayer = true
            button.isHidden = true
            button.invoke = { [weak self] in
                guard let self, displayed.indices.contains(index) else { return }
                onSelect?(displayed[index])
            }
            addSubview(button)
        }
    }

    required init?(coder: NSCoder) { nil }

    func update(frames: [NSRect], styles: [RowStyle], menu: SelectionFormatRowMenu, animate: Bool) {
        precondition(frames.count <= styles.count && styles.count <= buttons.count)
        let previous = displayed
        let next = Array(styles.prefix(frames.count))
        let area = frames.isEmpty ? NSRect.zero : frames.reduce(NSRect.null) { $0.union($1) }
        if next != displayed || frame != area {
            stopSliding()
            displayed = next
            frame = area
            isHidden = next.isEmpty
        }
        for (index, button) in buttons.enumerated() {
            button.isHidden = !frames.indices.contains(index)
            guard !button.isHidden else { continue }
            menu.configureShortcut(button, for: displayed[index])
            button.frame = frames[index].offsetBy(dx: -area.minX, dy: -area.minY)
        }
        guard animate, !next.isEmpty, next.first != previous.first else { return }
        // When growing from one slot to two, the old item is already at the right edge.
        let shiftsRight = previous.count == 2 && next.count == 2 && next.last == previous.first
        slideIn(count: shiftsRight ? 2 : 1)
    }

    private func slideIn(count: Int) {
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = -buttons[0].frame.width
        slide.toValue = 0
        slide.duration = 0.16
        slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        for button in buttons.prefix(count) {
            button.layer?.add(slide, forKey: Self.slideKey)
        }
    }

    func stopSliding() {
        for button in buttons { button.layer?.removeAnimation(forKey: Self.slideKey) }
    }
}
