import AppKit

@MainActor
func checkAppBrand(bundled: Bool) {
    if bundled {
        guard let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") else {
            preconditionFailure("스페이서 앱 아이콘이 없습니다.")
        }
        precondition(NSImage(contentsOf: icon)?.isValid == true)
        precondition(Bundle.main.url(forResource: "Logo", withExtension: "png") == nil)
    }
    for mode in [NSAppearance.Name.aqua, .darkAqua] {
        NSAppearance(named: mode)!.performAsCurrentDrawingAppearance {
            if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
                precondition(rgb(.padoInk) == rgb(.labelColor))
                precondition(rgb(.padoPaper) == rgb(.textBackgroundColor))
            } else {
                let dark = mode == .darkAqua
                precondition(rgb(.padoInk) == (dark ? 0xEEE9DD : 0x342F30))
                precondition(rgb(.padoChrome) == (dark ? 0x342F30 : 0xEEE9DD))
                precondition(rgb(.padoPaper) == (dark ? 0x242122 : 0xFFFEFB))
            }
        }
    }
}

private func rgb(_ color: NSColor) -> Int {
    let value = color.usingColorSpace(.sRGB)!
    return [value.redComponent, value.greenComponent, value.blueComponent]
        .reduce(0) { ($0 << 8) | Int(($1 * 255).rounded()) }
}
