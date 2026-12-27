import AppKit

/// The sidebar can be narrower than the three filter labels, especially with an unread count.
final class CommentFilterPicker: NSView {
    let segments: NSSegmentedControl
    let picker = NSPopUpButton()

    init() {
        let titles = ["진행 중", "해결됨", "받은 댓글"]
        segments = NSSegmentedControl(labels: titles, trackingMode: .selectOne, target: nil, action: nil)
        super.init(frame: .zero)
        segments.segmentDistribution = .fillProportionally
        picker.addItems(withTitles: titles)
        picker.target = self
        picker.action = #selector(choose)
        for view in [segments, picker] as [NSControl] {
            view.font = .r6Font()
            view.setAccessibilityLabel("표시할 댓글")
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { nil }

    func show(_ filter: CommentFilter?, unread: Int) {
        isHidden = filter == nil
        guard let filter else { return }
        let inbox = CommentFilter.inbox.rawValue
        let title = unread == 0 ? "받은 댓글" : "받은 댓글 \(unread)"
        segments.setLabel(title, forSegment: inbox)
        picker.item(at: inbox)?.title = title
        segments.selectedSegment = filter.rawValue
        picker.selectItem(at: filter.rawValue)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let compact = bounds.width < segments.fittingSize.width
        segments.isHidden = compact
        picker.isHidden = !compact
        if compact { picker.frame = bounds }
        else { segments.frame = bounds }
    }

    @objc private func choose() {
        guard let filter = CommentFilter(rawValue: picker.indexOfSelectedItem) else { return }
        segments.selectedSegment = filter.rawValue
        segments.sendAction(segments.action, to: segments.target)
    }
}
