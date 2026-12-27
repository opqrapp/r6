import AppKit

extension NSFont {
    // Keep the system font for Latin and digits, including during marked text updates.
    static func r6Font(ofSize size: CGFloat = systemFontSize, weight: Weight = .regular) -> NSFont {
        let system = systemFont(ofSize: size, weight: weight)
        let hangul = switch weight {
        case .bold: "NanumSquareNeo-dEb"
        case .medium, .semibold: "NanumSquareNeo-cBd"
        default: "NanumSquareNeo-bRg"
        }
        guard let fallback = NSFont(name: hangul, size: size) else { return system }
        let descriptor = system.fontDescriptor.addingAttributes([.cascadeList: [fallback.fontDescriptor]])
        return NSFont(descriptor: descriptor, size: size) ?? system
    }
}

extension NSMenu {
    static func r6Menu(title: String = "") -> NSMenu {
        let menu = NSMenu(title: title)
        menu.font = .r6Font(ofSize: menu.font.pointSize)
        return menu
    }
}

extension NSTextField {
    static func r6Label(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .r6Font()
        return label
    }
}
