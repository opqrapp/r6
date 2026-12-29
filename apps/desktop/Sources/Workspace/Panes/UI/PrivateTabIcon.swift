import AppKit

@MainActor
enum PrivateTabIcon {
    static let help = "나만 볼 수 있는 초안"

    static func help(for visibility: WorkspaceEntry.Visibility) -> String? {
        switch visibility {
        case .workspace: nil
        case .draft: help
        case .personal: "나만 볼 수 있는 문서"
        }
    }

    static let image: NSImage = {
        let icon = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { _ in
            NSColor.black.setStroke()
            let page = NSBezierPath()
            page.lineWidth = 1.4
            page.lineJoinStyle = .round
            page.lineCapStyle = .round
            page.setLineDash([1.7, 2.6], count: 2, phase: 0)
            page.move(to: NSPoint(x: 9, y: 1.5))
            page.line(to: NSPoint(x: 3, y: 1.5))
            page.line(to: NSPoint(x: 3, y: 14.5))
            page.line(to: NSPoint(x: 13, y: 14.5))
            page.line(to: NSPoint(x: 13, y: 5.5))
            page.stroke()

            let corner = NSBezierPath()
            corner.lineWidth = 1.3
            corner.lineJoinStyle = .round
            corner.move(to: NSPoint(x: 9, y: 1.5))
            corner.line(to: NSPoint(x: 9, y: 5.5))
            corner.line(to: NSPoint(x: 13, y: 5.5))
            corner.close()
            corner.stroke()
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = help
        return icon
    }()
}
