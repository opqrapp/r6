import CoreGraphics

/// In editor coordinates. A short image can use the space beside it only at the end of its row.
struct ImageControlLayout {
    let grip: CGRect
    let toolbar: CGRect
    let compact: Bool

    static func resizedWidth(from start: Int, delta: CGFloat, maximum: Int) -> Int {
        assert((48...480).contains(start) && (48...480).contains(maximum))
        guard delta.isFinite else { return start }
        return Int(min(CGFloat(maximum), max(48, CGFloat(start) + delta.rounded())))
    }

    init(pixels: CGRect, visible: CGRect, endOfRow: Bool, editing: Bool, resizable: Bool) {
        let rect = pixels.intersection(visible)
        assert(!rect.isEmpty)
        let height = min(46, rect.height)
        let handle = CGRect(x: pixels.maxX - 18, y: rect.midY - height / 2, width: 18, height: height)
        grip = editing && resizable && rect.contains(handle) ? handle : .null
        let width: CGFloat = editing ? 88 : 60
        var candidate = CGRect(x: rect.maxX - width - 5, y: rect.minY + 5, width: width, height: 32)
        if !rect.contains(candidate) || candidate.intersects(grip) {
            if endOfRow && rect.maxX + width + 4 <= visible.maxX && rect.height >= 32 {
                candidate.origin = CGPoint(x: rect.maxX + 4, y: rect.minY)
            } else if rect.width >= width + 26 && rect.height >= 32 {
                candidate.origin = CGPoint(x: rect.maxX - width - 23, y: rect.minY)
            } else {
                // Keep the overflow button over this image, including on adjacent 48pt thumbnails.
                candidate = CGRect(x: rect.minX + 1, y: rect.minY, width: 28, height: 28)
            }
        }
        compact = candidate.width < width
        toolbar = visible.contains(candidate) && !candidate.intersects(grip) ? candidate : .null
        assert(toolbar.isNull || visible.contains(toolbar))
    }
}
