import Foundation

/// The first badge and menu take 45 pt. Additional badges overlap their neighbor.
struct PresenceAvatarLayout: Equatable {
    static let capacity = 4
    static let step: CGFloat = 18
    static let compactWidth: CGFloat = 45

    private let slots: Int
    private let following: Bool

    init(peers: Int, following: Bool) {
        assert(peers >= 0 && (!following || peers > 0))
        slots = min(peers, Self.capacity)
        self.following = following
    }

    func width(available: CGFloat) -> CGFloat {
        if slots == 0 { return 26 }
        if following { return available < 112 ? Self.compactWidth : min(156, available) }
        let count = visibleSlots(in: available)
        return Self.compactWidth + CGFloat(count - 1) * Self.step
    }

    func visibleSlots(in width: CGFloat) -> Int {
        let extra = max(0, width - Self.compactWidth)
        let count = 1 + Int(min(CGFloat(Self.capacity - 1), extra / Self.step))
        return min(slots, count)
    }
}
