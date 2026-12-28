import AppKit

struct SidebarDropZone: Equatable {
    let placement: SidebarPlacement
    let frame: CGRect
    let marker: CGFloat?

    init(_ placement: SidebarPlacement, _ frame: CGRect, marker: CGFloat? = nil) {
        self.placement = placement
        self.frame = frame
        self.marker = marker
    }
}

/// This view paints only valid destinations. The editor and the tab strip stay unobstructed.
final class SidebarDropOverlay: NSView {
    private(set) var zones: [SidebarDropZone] = []
    private(set) var active: SidebarPlacement?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(_ candidates: [SidebarDropZone], at point: CGPoint) {
        let next = candidates.first { $0.frame.contains(point) }?.placement
        guard next != active || zones != candidates else { return }
        zones = candidates
        active = next
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        for zone in zones {
            let rect = convert(zone.frame, from: nil)
            let selected = zone.placement == active
            let accent = NSColor.controlAccentColor
            if let marker = zone.marker {
                let x = convert(CGPoint(x: marker, y: zone.frame.midY), from: nil).x
                accent.withAlphaComponent(selected ? 0.23 : 0.07).setFill()
                rect.insetBy(dx: 0, dy: 1).fill()
                let width: CGFloat = selected ? 4 : 2
                let line = CGRect(x: x - width / 2, y: rect.minY + 3, width: width, height: rect.height - 6)
                accent.withAlphaComponent(selected ? 1 : 0.62).setFill()
                line.fill()
                continue
            }
            let path = NSBezierPath(rect: rect.insetBy(dx: 2, dy: 2))
            accent.withAlphaComponent(selected ? 0.23 : 0.07).setFill()
            path.fill()
            accent.withAlphaComponent(selected ? 1 : 0.58).setStroke()
            path.lineWidth = selected ? 2 : 1
            path.stroke()
            drawLabel(zone.placement, in: rect, selected: selected)
        }
    }

    private func drawLabel(_ placement: SidebarPlacement, in area: CGRect, selected: Bool) {
        let (text, padding): (String, CGFloat) = switch placement {
        case .full: ("전체", 3)
        case .split(let mode, let above): (mode.sidebarTitle + (above ? " 위" : " 아래"), 7)
        case .icons: ("+", 7)
        }
        let label = NSAttributedString(string: text, attributes: [
            .font: NSFont.r6Font(ofSize: 11, weight: .semibold),
            .foregroundColor: selected ? NSColor.white : NSColor.padoInk
        ])
        let size = label.boundingRect(with: area.size, options: .usesLineFragmentOrigin).integral.size
        let rect = CGRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(),
                          width: size.width, height: size.height)
        (selected ? NSColor.controlAccentColor : NSColor.padoPaper).setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: -padding, dy: -3), xRadius: 5, yRadius: 5).fill()
        label.draw(with: rect, options: .usesLineFragmentOrigin)
    }
}
