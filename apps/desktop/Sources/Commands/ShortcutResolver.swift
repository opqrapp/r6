import Foundation

/// Intercept only non-native keys. Sharing a key with a conditional rule also removes
/// its unconditional fallback from AppKit, so the menu cannot bypass the condition.
struct ShortcutResolver {
    private var groups: [CommandStroke: [DesktopCommand]] = [:]
    private let conditions: [String: CommandWhen]
    private(set) var menu: [String: CommandShortcut] = [:]

    init(_ bindings: CommandBindings) {
        conditions = bindings.conditions
        for row in bindings.rows {
            if let key = row.shortcut { groups[key.first, default: []].append(row) }
        }
        for row in bindings.rows.reversed() where row.when.isEmpty && menu[row.id] == nil {
            guard let key = row.shortcut, groups[key.first]?.count == 1 else { continue }
            menu[row.id] = key
            if key.second == nil { groups.removeValue(forKey: key.first) }
        }
    }

    var isEmpty: Bool { groups.isEmpty }

    func matches(_ row: DesktopCommand, context: [String: String]) -> Bool {
        row.when.isEmpty || conditions[row.when]?.matches(context) == true
    }

    /// For the palette, omit bindings currently shadowed by a higher-priority condition.
    func activeKeys(in rows: [DesktopCommand], context: [String: String]) -> [String: [CommandShortcut]] {
        var active = [String: [CommandShortcut]]()
        var choices = [CommandStroke: Choice]()
        for first in groups.keys { choices[first] = resolve(first, context: context) }
        for row in rows.reversed() {
            guard let key = row.shortcut else { continue }
            let owner: String?
            switch choices[key.first] {
            case .single(let id): owner = key.second == nil ? id : nil
            case .chord(let seconds): owner = key.second.flatMap { seconds[$0] }
            case nil: owner = menu[row.id] == key ? row.id : nil
            }
            if owner == row.id, active[row.id]?.contains(key) != true {
                active[row.id, default: []].append(key)
            }
        }
        return active
    }

    enum Choice: Equatable {
        case single(String)
        case chord([CommandStroke: String])
    }

    func resolve(_ first: CommandStroke, context: @autoclosure () -> [String: String]) -> Choice? {
        guard let candidates = groups[first] else { return nil }
        let values = candidates.contains { !$0.when.isEmpty } ? context() : [:]
        var choices = [CommandStroke: String]()
        for row in candidates.reversed() where matches(row, context: values) {
            if let second = row.shortcut?.second {
                if choices[second] == nil { choices[second] = row.id }
            } else if choices.isEmpty { return .single(row.id) }
        }
        return choices.isEmpty ? nil : .chord(choices)
    }
}
