import AppKit

extension CommandBindings {
    static func rejection(for shortcut: CommandShortcut) -> String? {
        let first = shortcut.first
        let flags = first.modifiers
        guard first.isRecordable, first.functionNumber != nil || !flags.isDisjoint(with: [.command, .control]) else {
            return "첫 키에 ⌘ 또는 ⌃를 함께 누르거나 기능 키를 사용하세요."
        }
        if let second = shortcut.second {
            guard second.isRecordable, second.key != "\u{1b}", second.key != "\r" || !second.modifiers.isEmpty else {
                return "두 번째 키로 사용할 수 없는 조합입니다."
            }
            if second.isSystemShortcut { return "macOS에서 사용하는 단축키입니다." }
        }
        if flags == .command && (first.key == "[" || first.key == "]") {
            return "본문 들여쓰기와 내어쓰기에 사용하는 단축키입니다."
        }
        if first.isSystemShortcut { return "macOS에서 사용하는 단축키입니다." }
        if first.key == "\r" || first.key == "\u{1b}" {
            return "입력 확정이나 취소에 사용하는 키입니다."
        }
        return nil
    }
}

extension CommandStroke {
    init?(fields: [String: Any]) {
        guard let key = fields["key"] as? String, key.unicodeScalars.count == 1,
              let number = fields["modifiers"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let raw = number as? UInt else { return nil }
        self.init(key, NSEvent.ModifierFlags(rawValue: raw))
    }

    var isRecordable: Bool {
        let allowed: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        guard modifiers.isSubset(of: allowed) else { return false }
        if functionNumber != nil { return true }
        switch key {
        case "\t", "\r", " ", "\u{7f}", "\u{f728}", "\u{f729}", "\u{f72b}", "\u{f72c}", "\u{f72d}",
             "\u{f700}", "\u{f701}", "\u{f702}", "\u{f703}": return true
        default: return "abcdefghijklmnopqrstuvwxyz0123456789-=[],./;'\\".contains(key)
        }
    }

    var isSystemShortcut: Bool {
        if key == " " || key == "\t" && modifiers.contains(.command) { return !modifiers.isEmpty }
        guard modifiers.contains(.command) else { return false }
        return (modifiers == [.command, .option] && key == "d")
            || (modifiers == [.command, .control] && (key == "q" || key == "f"))
            || (modifiers.contains(.shift) && ("3456".contains(key) || key == "q"))
    }
}
