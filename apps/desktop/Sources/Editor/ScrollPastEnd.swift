import AppKit

extension OutlineEditor {
    override func adjustScroll(_ newVisible: NSRect) -> NSRect {
        var adjusted = super.adjustScroll(newVisible)
        // On short documents TextKit can snap past the end and jump back on the next edit.
        // Leave long jumps to TextKit while it replaces estimated paragraph heights.
        let limit = max(bounds.minY, bounds.maxY - adjusted.height)
        if adjusted.minY > limit, textBottom <= adjusted.height {
            adjusted.origin.y = limit
        }
        return adjusted
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        observeLiveScroll()
        guard superview is NSClipView else { return }
        // TextKit lays out the text. Only the editor sizes the scrollable surface,
        // so typing cannot shrink it to the text height between two layout passes.
        isVerticallyResizable = false
        minSize = .zero
        textContainer?.heightTracksTextView = false
        textContainer?.size.height = .greatestFiniteMagnitude
        needsLayout = true
    }

    // The editor also covers the empty space below the last line, so clicks and drops
    // there still reach the text view. Keep that space out of end-of-text checks.
    var textBottom: CGFloat {
        textContainerOrigin.y + (textLayoutManager?.usageBoundsForTextContainer.maxY ?? 0)
    }

    func updateScrollHeight() {
        guard composition.pending == nil,
              let clip = superview as? NSClipView, clip.bounds.height > 0,
              let manager = textLayoutManager else { return }
        let viewport = clip.bounds.height
        var bottom = textBottom
        let offset: CGFloat
        if manager.documentRange.isEmpty {
            offset = 0
            bottom = 0
        } else if let row = lastRow(in: manager, nearEnd: bottom <= clip.bounds.maxY) {
            // A wrapped line has no paragraph gap to hide the preceding line in.
            let wrapped = row.last.minY > row.first.minY
            let gap = wrapped ? 0 : Self.workspaceVerticalInset
            offset = row.index == 0 && !wrapped ? 0 : max(0, row.last.minY - gap)
            bottom = row.last.maxY
        } else {
            // TextKit can still report the previous height on the first edit.
            let step = paragraphFonts.bodyRowHeight
            let minimum = CGFloat(lines.indices.last ?? 0) * step
            offset = max(minimum, bottom - step)
        }
        // A single image can be taller than the entire viewport.
        let height = max(viewport + floor(offset), ceil(bottom + textContainerInset.height))
        guard height.isFinite, height != frame.height else { return }
        assert(height >= viewport)
        setFrameSize(NSSize(width: frame.width, height: height))
    }

    private func lastRow(in manager: NSTextLayoutManager, nearEnd: Bool) -> RowLayout? {
        let end = manager.documentRange.endLocation
        // A short document can fit entirely before the viewport range catches up.
        guard nearEnd || manager.textViewportLayoutController.viewportRange?.endLocation.compare(end) == .orderedSame,
              let location = manager.location(end, offsetBy: -1) else { return nil }
        var last: RowLayout?
        manager.enumerateTextLayoutFragments(from: location, options: [.ensuresLayout, .ensuresExtraLineFragment]) { part in
            if let fragment = part as? OutlineFragment { last = self.rows(in: fragment).last }
            return false
        }
        guard let last, last.index == lines.indices.last else { return nil }
        return last
    }
}
