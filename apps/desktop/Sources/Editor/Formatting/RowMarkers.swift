import AppKit

// The stack follows the current path. A child's counter ends with its parent.
struct ListNumbers {
    private var counts: [Int] = []

    init(rows: OutlineRows, startingAt first: Int) {
        // A focused branch can begin partway through a numbered list.
        guard first > 0, rows[first].style == .numbered else { return }
        let depth = rows[first].depth
        var previous = 0
        for row in rows[..<first].reversed() where row.depth <= depth {
            guard row.depth == depth, row.style == .numbered else { break }
            previous += 1
        }
        counts = [previous]
    }

    mutating func next(_ style: RowStyle, depth: Int) -> Int {
        assert(depth >= 0 && depth <= counts.count)
        if depth == counts.count { counts.append(0) }
        if depth + 1 < counts.count { counts.removeLast(counts.count - depth - 1) }
        counts[depth] = style == .numbered ? counts[depth] + 1 : 0
        return counts[depth]
    }
}

extension RowLayout.Controls {
    var markerWidth: CGFloat { Self.markerWidth(for: style, number: number) }

    static func markerWidth(for style: RowStyle, number: Int) -> CGFloat {
        switch style {
        case .checked, .unchecked: 26
        case .code: 14
        case .quote: 16
        case .numbered: 26 + CGFloat(max(0, String(number).count - 1)) * 10
        default: 0
        }
    }
}

extension RowLayout {
    var contentLeft: CGFloat { first.minX - controls.markerWidth }

    var taskButton: CGRect? {
        guard controls.style == .unchecked || controls.style == .checked else { return nil }
        return CGRect(x: contentLeft - 2, y: first.midY - 11, width: 22, height: 22)
    }

    func drawMarker() {
        switch controls.style {
        case .checked, .unchecked:
            guard let rect = taskButton?.insetBy(dx: 2.5, dy: 2.5) else { return }
            let box = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
            if controls.style == .checked {
                NSColor.controlAccentColor.setFill()
                box.fill()
                let mark = NSBezierPath()
                mark.move(to: CGPoint(x: rect.midX - 4, y: rect.midY))
                mark.line(to: CGPoint(x: rect.midX - 1, y: rect.midY + 3))
                mark.line(to: CGPoint(x: rect.midX + 4, y: rect.midY - 3))
                mark.lineWidth = 2
                mark.lineCapStyle = .round
                mark.lineJoinStyle = .round
                NSColor.white.setStroke()
                mark.stroke()
            } else {
                NSColor.secondaryLabelColor.setStroke()
                box.lineWidth = 1.5
                box.stroke()
            }
        case .numbered:
            let label = NSAttributedString(string: "\(controls.number).", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor
            ])
            let size = label.size()
            label.draw(at: CGPoint(x: first.minX - 8 - size.width, y: first.midY - size.height / 2))
        case .quote:
            let bar = CGRect(x: contentLeft + 1, y: first.minY, width: 3, height: last.maxY - first.minY)
            NSColor.secondaryLabelColor.setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
        default: break
        }
    }
}
