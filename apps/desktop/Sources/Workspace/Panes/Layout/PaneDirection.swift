enum PaneDirection: String, CaseIterable {
    case left, right, up, down

    var verticalDivider: Bool { self == .left || self == .right }
    var before: Bool { self == .left || self == .up }
}
