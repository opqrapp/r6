import AppKit

/// 편집 화면의 모래와 먹빛. 대비 증가 설정에서는 시스템 색상을 따른다.
extension NSColor {
    static let padoInk = pado(light: 0x342F30, dark: 0xEEE9DD, contrast: .labelColor)
    static let padoPaper = pado(light: 0xFFFEFB, dark: 0x242122, contrast: .textBackgroundColor)
    static let padoChrome = pado(light: 0xEEE9DD, dark: 0x342F30, contrast: .windowBackgroundColor)
    static let padoSidebar = pado(light: 0xF6F3EB, dark: 0x2D2929, contrast: .windowBackgroundColor)
    static let padoPopover = pado(light: 0xFFFCF7, dark: 0x393435, contrast: .windowBackgroundColor)
    static let padoSelection = pado(light: 0xE7E0D1, dark: 0x534C48, contrast: .unemphasizedSelectedContentBackgroundColor)
    static let padoSecondary = pado(light: 0x6C655E, dark: 0xC6BDB0, contrast: .secondaryLabelColor)
    static let padoSeparator = pado(light: 0xE3DDD0, dark: 0x554D49, contrast: .separatorColor)

    static let padoTabSelected = pado(light: 0xFFFEFB, dark: 0x484142, contrast: .textBackgroundColor)
    static let padoTabInactive = pado(light: 0xF6F3EB, dark: 0x40393A, contrast: .unemphasizedSelectedContentBackgroundColor)
    static let padoTabOutline = pado(light: 0xCFC6B5, dark: 0x5A5151, contrast: .secondaryLabelColor)
    static let padoTabCloseHover = pado(light: 0xE2DBCE, dark: 0x5E5556, contrast: .quaternaryLabelColor)

    private static func pado(light: UInt32, dark: UInt32, contrast: NSColor) -> NSColor {
        let day = NSColor(padoRGB: light)
        let night = NSColor(padoRGB: dark)
        return NSColor(name: nil) { appearance in
            if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast { return contrast }
            return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? night : day
        }
    }

    private convenience init(padoRGB rgb: UInt32) {
        precondition(rgb <= 0xFFFFFF)
        self.init(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}
