import CoreGraphics

/// Coordinates are relative to the flipped editor. Never change the width of
/// its text container to create space for comments.
enum CommentMarginPlacement {
    static let width: CGFloat = 286
    static let minimumViewport: CGFloat = 800

    static func frame(in viewport: CGRect, mark: CGRect, height: CGFloat, below: CGFloat,
                      occupied: [CGRect], width: CGFloat = Self.width) -> CGRect? {
        guard viewport.width >= minimumViewport, viewport.intersects(mark),
              width > 0, width <= viewport.width - 40,
              height > 0, height <= viewport.height - 16 else { return nil }
        let ideal = round(mark.midY - 22)
        let top = max(viewport.minY + 8, below, min(ideal, viewport.maxY - height - 8))
        let card = CGRect(x: floor(viewport.maxX - width - 20), y: top, width: width, height: height)
        guard top <= ideal + 160, card.maxY <= viewport.maxY - 8, card.minX > mark.maxX,
              !occupied.contains(where: { $0.intersects(card) }) else { return nil }
        assert(viewport.contains(card))
        return card
    }
}
