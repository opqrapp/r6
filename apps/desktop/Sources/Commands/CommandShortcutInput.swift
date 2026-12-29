import AppKit

extension CommandStroke {
    init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key: String?
        switch event.keyCode {
        case 36, 76: key = "\r"
        case 48: key = "\t"
        case 51: key = "\u{7f}"
        case 53: key = "\u{1b}"
        default:
            // Resolve the active layout without the Shift, Control or Option glyph transformation.
            let layout: NSEvent.ModifierFlags = flags.contains(.command) ? .command : []
            if let special = event.specialKey, special.rawValue >= 0xf700, let scalar = UnicodeScalar(special.rawValue) {
                key = String(scalar)
            } else {
                key = event.characters(byApplyingModifiers: layout) ?? event.charactersIgnoringModifiers
            }
        }
        guard let key, key.unicodeScalars.count == 1 else { return nil }
        self.init(key.lowercased(), flags)
    }
}

extension CommandShortcut {
    init?(event: NSEvent) {
        guard let stroke = CommandStroke(event: event) else { return nil }
        self.init(first: stroke)
    }
}

extension CommandShortcut {
    init?(settings: String) {
        let parts = settings.lowercased().split(whereSeparator: \.isWhitespace)
        guard (1...2).contains(parts.count), let first = CommandStroke(settings: parts[0]) else { return nil }
        if parts.count == 1 { self.init(first: first); return }
        guard let second = CommandStroke(settings: parts[1]) else { return nil }
        self.init(first: first, second: second)
    }
}

private extension CommandStroke {
    init?(settings: Substring) {
        let fields = settings.split(separator: "+", omittingEmptySubsequences: false)
        guard let key = fields.last, !key.isEmpty else { return nil }
        var modifiers: NSEvent.ModifierFlags = []
        for field in fields.dropLast() {
            let flag: NSEvent.ModifierFlags
            switch field {
            case "cmd", "command", "meta": flag = .command
            case "ctrl", "control": flag = .control
            case "alt", "option": flag = .option
            case "shift": flag = .shift
            default: return nil
            }
            guard !modifiers.contains(flag) else { return nil }
            modifiers.insert(flag)
        }
        if let special = Self.specialNames[String(key)] {
            self.init(special, modifiers)
        } else if key.utf8.count == 1 {
            self.init(String(key), modifiers)
        } else { return nil }
    }

    static let specialNames: [String: String] = {
        var keys = ["tab": "\t", "enter": "\r", "return": "\r", "space": " ", "backspace": "\u{7f}",
                    "escape": "\u{1b}", "esc": "\u{1b}", "delete": "\u{f728}", "home": "\u{f729}",
                    "end": "\u{f72b}", "pageup": "\u{f72c}", "pagedown": "\u{f72d}", "up": "\u{f700}",
                    "down": "\u{f701}", "left": "\u{f702}", "right": "\u{f703}"]
        for number in 1...19 { keys["f\(number)"] = String(UnicodeScalar(0xf703 + number)!) }
        return keys
    }()
}
