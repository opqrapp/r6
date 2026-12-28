import AppKit

extension NSFont {
    // A Latin-only family uses the same Korean fallback as the system font.
    static func r6Font(ofSize size: CGFloat = systemFontSize, weight: Weight = .regular,
                       family: String? = nil) -> NSFont {
        let primary = family.flatMap { name in
            let descriptor = NSFontDescriptor(fontAttributes: [
                .family: name, .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue]
            ])
            return NSFont(descriptor: descriptor, size: size)
        } ?? systemFont(ofSize: size, weight: weight)
        let hangul = switch weight {
        case .bold: "NanumSquareNeo-dEb"
        case .medium, .semibold: "NanumSquareNeo-cBd"
        default: "NanumSquareNeo-bRg"
        }
        guard let fallback = NSFont(name: hangul, size: size) else { return primary }
        let descriptor = primary.fontDescriptor.addingAttributes([.cascadeList: [fallback.fontDescriptor]])
        return NSFont(descriptor: descriptor, size: size) ?? primary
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
