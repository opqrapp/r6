import AppKit

/// The two columns share only sidebar tools and never host document panes.
class SidebarColumn: NSView {
    static let headerHeight: CGFloat = 24
    static let minimumWidth: CGFloat = 180
    private static let gap: CGFloat = 7

    weak var controller: WorkspaceWindow?
    private var modes: [SidebarMode] = []
    private var headers: [SidebarMode: SidebarPanelHeader] = [:]
    private var dividers: [ExplorerDivider] = []
    private var frames: [SidebarMode: CGRect] = [:]
    private var previewHeights: [CGFloat]?
    private var side: SidebarSide = .right

    // AppKit reads this constant concurrently while positioning multi-item drag images.
    nonisolated override var isFlipped: Bool { true }

    private static func minimum(_ mode: SidebarMode) -> CGFloat {
        switch mode {
        case .pins: 104
        case .favorites: 72
        case .comments: 240
        case .search: 190
        case .organizations: 150
        case .settings: 270
        }
    }

    static func requiredHeight(_ modes: [SidebarMode]) -> CGFloat {
        modes.reduce(0) { $0 + minimum($1) } + CGFloat(max(0, modes.count - 1)) * gap
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.padoSidebar.setFill()
        bounds.fill()
    }

    func display(_ next: [SidebarMode], on side: SidebarSide, owner: WorkspaceWindow) {
        self.side = side
        if modes != next {
            modes = next
            previewHeights = nil
            for (mode, header) in headers where !next.contains(mode) {
                header.removeFromSuperview()
                headers[mode] = nil
            }
            for mode in next where headers[mode] == nil {
                let header = SidebarPanelHeader(mode: mode, owner: owner)
                headers[mode] = header
                addSubview(header)
            }
            dividers.forEach { $0.removeFromSuperview() }
            dividers = next.indices.dropLast().map { makeDivider($0) }
        }
        for mode in modes {
            if let view = owner.panel.content(mode), view.superview !== self {
                addSubview(view)
            }
            headers[mode]?.refresh()
        }
        needsLayout = true
    }

    func frameInWindow(_ mode: SidebarMode) -> CGRect {
        guard let rect = frames[mode], modes.contains(mode) else { return .zero }
        return convert(rect, to: nil)
    }

    // Reserve short panels first, then divide the rest in the saved proportions.
    private func heights() -> [CGFloat] {
        if let previewHeights { return previewHeights }
        guard let controller, modes.count > 1 else { return [bounds.height] }
        let weights = controller.sidebarLayout.weights(side)
        guard weights.count == modes.count else { return [] }
        var available = bounds.height - CGFloat(dividers.count) * Self.gap
        var result = modes.map(Self.minimum)
        var remaining = Array(modes.indices)
        while !remaining.isEmpty {
            let sum = remaining.reduce(CGFloat.zero) { $0 + weights[$1] }
            let space = available
            let small = remaining.filter { space * weights[$0] / sum < result[$0] }
            if small.isEmpty {
                for i in remaining { result[i] = space * weights[i] / sum }
                break
            }
            for i in small { available -= result[i] }
            remaining.removeAll { small.contains($0) }
        }
        return result
    }

    override func layout() {
        super.layout()
        guard let controller, !modes.isEmpty, !bounds.isEmpty else { return }
        let heights = heights()
        guard heights.count == modes.count else { return }
        frames.removeAll(keepingCapacity: true)
        var y: CGFloat = 0
        for (i, mode) in modes.enumerated() {
            let end = i == modes.count - 1 ? bounds.height : min(bounds.height, (y + heights[i]).rounded())
            let rect = CGRect(x: 0, y: y, width: bounds.width, height: max(0, end - y))
            frames[mode] = rect
            let (header, body) = rect.divided(atDistance: Self.headerHeight, from: .minYEdge)
            headers[mode]?.frame = header
            if let view = controller.panel.content(mode), view.superview === self, view.frame != body {
                view.frame = body
            }
            guard i < dividers.count else { continue }
            let divider = dividers[i]
            divider.frame = CGRect(x: 0, y: end, width: bounds.width, height: Self.gap)
            divider.setAccessibilityValue((100 * end / bounds.height).rounded())
            y = end + Self.gap
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let target = super.hitTest(point)
        if let target, let controller, NSApp.currentEvent?.type == .leftMouseDown,
           let mode = modes.first(where: { mode in
               guard let content = controller.panel.content(mode) else { return false }
               return target === content || target.isDescendant(of: content)
           }) {
            controller.dock.focus(mode)
        }
        return target
    }

    private func makeDivider(_ index: Int) -> ExplorerDivider {
        let divider = ExplorerDivider(frame: .zero)
        divider.setAccessibilityLabel(modes[index].sidebarTitle + " 패널 높이")
        divider.setAccessibilityHelp("위아래 방향키로 조절하고 Return으로 두 칸을 같은 높이로 나눕니다.")
        divider.onResize = { [weak self] windowY in
            guard let self else { return }
            guard let windowY else {
                previewHeights = nil
                needsLayout = true
                return
            }
            let y = convert(CGPoint(x: 0, y: windowY), from: nil).y
            adjust(index, y: y)
        }
        divider.onResizeEnd = { [weak self] in self?.commitResize() }
        divider.onEqualize = { [weak self] in
            self?.adjust(index, y: nil)
            self?.commitResize()
        }
        divider.onStep = { [weak self, weak divider] step in
            guard let self, let divider else { return }
            adjust(index, y: divider.frame.midY + 12 * step)
            commitResize()
        }
        addSubview(divider)
        return divider
    }

    private func adjust(_ i: Int, y: CGFloat?) {
        guard dividers.indices.contains(i), let top = frames[modes[i]], let bottom = frames[modes[i + 1]] else { return }
        let sum = top.height + bottom.height
        let low = Self.minimum(modes[i])
        let high = sum - Self.minimum(modes[i + 1])
        guard low <= high else { return }
        var values = modes.compactMap { frames[$0]?.height }
        guard values.count == modes.count else { return }
        let proposed = y.map { $0 - top.minY - Self.gap / 2 } ?? sum / 2
        values[i] = min(max(proposed.rounded(), low), high)
        values[i + 1] = sum - values[i]
        previewHeights = values
        needsLayout = true
    }

    private func commitResize() {
        guard let heights = previewHeights else { return }
        previewHeights = nil
        controller?.dock.resize(side, heights: heights)
        needsLayout = true
    }
}
