import Foundation

/// Each axis has its own clock. Movement during a fade resumes at the current opacity.
struct ScrollbarFade {
    private static let appear = 0.100
    private static let hold = 0.400
    private static let disappear = 0.220

    private var start: TimeInterval = 0
    private var from: Double = 0
    private var last: TimeInterval?
    private(set) var pinned = false

    mutating func show(at time: TimeInterval, pinned: Bool) {
        assert(time.isFinite && time >= (last ?? 0))
        if !self.pinned, time >= (last ?? -.infinity) + Self.hold {
            from = opacity(at: time, reduceMotion: false)
            start = time
        }
        self.pinned = pinned
        last = time
        assert(start <= time && (0...1).contains(from))
    }

    func opacity(at time: TimeInterval, reduceMotion: Bool) -> Double {
        guard let last else { return 0 }
        let elapsed = time - (last + Self.hold)
        if !pinned && elapsed >= 0 {
            guard !reduceMotion, elapsed < Self.disappear else { return 0 }
            let t = elapsed / Self.disappear
            return 1 - t * t * (3 - 2 * t)
        }
        if reduceMotion { return 1 }
        let remaining = 1 - min(1, max(0, time - start) / Self.appear)
        return 1 - (1 - from) * remaining * remaining
    }

    // Sleep through the hold and stop completely when hidden or held by the pointer.
    func nextUpdate(at time: TimeInterval, reduceMotion: Bool) -> TimeInterval? {
        guard let last else { return nil }
        if !reduceMotion && time < start + Self.appear { return 0 }
        if pinned { return nil }
        let wait = last + Self.hold - time
        if wait > 0 { return wait }
        return !reduceMotion && wait > -Self.disappear ? 0 : nil
    }
}
