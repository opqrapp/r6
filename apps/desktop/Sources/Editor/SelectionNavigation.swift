import AppKit

final class OutlineSelectionNavigation: NSTextSelectionNavigation {
    init(_ manager: NSTextLayoutManager) {
        let original = manager.textSelectionNavigation
        super.init(dataSource: manager)
        allowsNonContiguousRanges = original.allowsNonContiguousRanges
        rotatesCoordinateSystemForLayoutOrientation = original.rotatesCoordinateSystemForLayoutOrientation
    }

    override func textSelections(interactingAt point: CGPoint, inContainerAt location: any NSTextLocation,
                                 anchors: [NSTextSelection], modifiers: Modifier, selecting: Bool,
                                 bounds: CGRect) -> [NSTextSelection] {
        var hit = point
        if modifiers.isDisjoint(with: [.multiple, .visual]), bounds.isEmpty || bounds.contains(point),
           let manager = textSelectionDataSource as? NSTextLayoutManager,
           let fragment = manager.textLayoutFragment(for: point) {
            let frame = fragment.layoutFragmentFrame
            let line = fragment.textLineFragment(forVerticalOffset: point.y - frame.minY, requiresExactMatch: true)
            // TextKit can snap a hit below the visual line's midpoint to its end, ignoring x.
            if let rect = line?.typographicBounds.offsetBy(dx: frame.minX, dy: frame.minY),
               rect.contains(point), point.y > rect.midY, bounds.isEmpty || rect.midY >= bounds.minY {
                hit.y = rect.midY
            }
        }
        return super.textSelections(interactingAt: hit, inContainerAt: location, anchors: anchors,
                                    modifiers: modifiers, selecting: selecting, bounds: bounds)
    }
}
