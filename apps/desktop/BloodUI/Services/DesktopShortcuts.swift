import AppKit

@MainActor
final class DesktopShortcuts {
    private struct Legacy: Decodable {
        let op, a, mods, second_mods, condition: UInt64
        let key, second: String
        var stroke: ShortcutStroke { .init(key: key, mods: mods, second: second, second_mods: second_mods) }
    }

    private struct Configuration: Decodable {
        let commands: [ShortcutDefinition]
        let defaults: [Legacy]
        let legacy: [Legacy]
    }

    private struct Change: Decodable {
        let index, command: UInt64
        let expression: String
        let stroke: ShortcutStroke
    }

    private struct SearchResult: Encodable {
        struct Match: Encodable {
            let index: Int
            let showsID: Bool
        }
        let query: String
        let rows: [Match]
    }

    private struct Key: Encodable {
        let op, a, index, menu: UInt64
        let label, exactQuery, expression, title, id, category: String
        let custom, reset, fixed: Bool
    }

    private struct Page: Encodable {
        let revision: UInt64
        let recovered: Bool
        let keys: [Key]
    }

    private let storage = "r6.blood.commandBindings.v1"
    private let defaults: UserDefaults?
    private var bindings = CommandBindings(commands: [], configurable: [])
    private var resolver = ShortcutResolver(CommandBindings(commands: [], configurable: []))
    private var commands = [DesktopCommand]()
    private var adjustable = Set<String>()
    private var actions = [String: ShortcutDefinition]()
    private var direct = [CommandStroke: String]()
    private(set) var revision: UInt64 = 0
    private var page = Data()

    private let sync: Bool

    init(defaults: UserDefaults? = nil, sync: Bool? = nil) {
        #if R6_BLOOD_TESTS
        self.sync = sync ?? false
        #else
        self.sync = sync ?? (WorktreeProfile.current?.isSync != false)
        #endif
        #if !R6_RELEASE
        if FindExampleHost.requested { self.defaults = nil; return }
        #endif
        #if R6_BLOOD_TESTS
        self.defaults = defaults
        #else
        self.defaults = defaults ?? .standard
        #endif
    }

    func perform(_ op: UInt64, id: UInt64, parent: UInt64, data: Data) throws -> Data {
        let decoder = JSONDecoder()
        switch op {
        case 40:
            if revision == 0 { try install(decoder.decode(Configuration.self, from: data)) }
            return page
        case 44: return revision == id ? Data() : page
        case 41:
            let event = try decoder.decode(ShortcutEvent.self, from: data)
            let isPrivate = !event.file && DesktopService.shared.privateDocument(event.document)
            return try JSONEncoder().encode(resolve(event, isPrivate: isPrivate))
        case 42:
            guard id == revision else { throw BindingIssue("다른 창에서 단축키가 바뀌었습니다. 다시 선택하세요.") }
            try publish(changedBindings(decoder.decode(Change.self, from: data)), persist: true)
            return page
        case 43:
            guard id == revision else { throw BindingIssue("단축키 목록이 바뀌었습니다. 다시 검색하세요.") }
            if parent == 8 { return try preview(decoder.decode(Change.self, from: data)) }
            // The table requests display metadata. Index-only callers use
            // the same matching and ordering without changing their format.
            let raw: String
            if parent & 4 != 0 {
                let shortcut = try decoder.decode(ShortcutStroke.self, from: data).value()
                raw = ShortcutSearch.exactQuery(for: shortcut)
            } else {
                raw = String(decoding: data, as: UTF8.self)
            }
            let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let extras = query.lowercased() == "@source:blood"
            let search = ShortcutSearch(extras ? "" : query)
            var indices = bindings.rows.indices.filter { index in
                let row = bindings.rows[index]
                let action = actions[row.id]
                if !sync && action?.syncOnly == true { return false }
                if extras { return action?.isExtension == true }
                // Keep extra commands discoverable by query or after customization.
                if action?.isExtension == true && !bindings.isCustomized(row.id) &&
                    (query.isEmpty || query.lowercased() == "@source:default") { return false }
                return search.matches(row, customized: row.isUserBinding)
            }
            if parent & 1 != 0 {
                indices.reverse()
            } else {
                indices.sort { ShortcutSearch.comesBefore(bindings.rows[$0], bindings.rows[$1]) }
            }
            if parent & 2 != 0 {
                let rows = indices.map { SearchResult.Match(index: $0, showsID: search.showsID(for: bindings.rows[$0])) }
                return try JSONEncoder().encode(SearchResult(query: raw, rows: rows))
            }
            return try JSONEncoder().encode(indices)
        default: throw AccountError.invalid
        }
    }

    private func install(_ config: Configuration) throws {
        guard !config.commands.isEmpty, config.commands.count <= 1024 else { throw AccountError.invalid }
        var byID = [String: ShortcutDefinition]()
        var definitions = [DesktopCommand]()
        for command in config.commands {
            guard !command.title.isEmpty, byID[command.id] == nil else { throw AccountError.invalid }
            byID[command.id] = command
            let binding = config.defaults.first { $0.op == command.op && $0.a == command.a }
            let key = try command.fixed ?? binding?.stroke.value()
            definitions.append(DesktopCommand(id: command.id, title: command.title, shortcut: key,
                                              category: command.category))
        }
        definitions.append(contentsOf: ShortcutDefinition.systemCommands)
        actions = byID
        commands = definitions
        adjustable = Set(config.commands.filter { $0.fixed == nil }.map(\.id))
        let saved = defaults?.data(forKey: storage) ?? defaults?.data(forKey: "r6.commandBindings.v3")
            ?? defaults?.data(forKey: "r6.commandBindings.v2") ?? defaults?.data(forKey: "r6.commandBindings.v1")
        var initial = CommandBindings(commands: commands, configurable: adjustable, data: saved)
        if saved == nil && !config.legacy.isEmpty { try migrate(config.legacy, into: &initial) }
        try publish(initial, persist: saved == nil && !initial.edits.isEmpty)
    }

    private func migrate(_ legacy: [Legacy], into bindings: inout CommandBindings) throws {
        let names = ["", "editorFocus", "editorFocus && editorHasSelection", "editorFocus && inCodeBlock",
                     "searchInputFocus", "editorFocus && canEdit", "editorFocus && editorReadonly",
                     "hasMultipleTabs", "multipleEditorGroups", "inputFocus"]
        guard legacy.count <= commands.count else { return }
        for old in legacy {
            guard let (id, _) = actions.first(where: { $0.value.op == old.op && $0.value.a == old.a }),
                  old.condition < names.count, let row = bindings.rows.first(where: { $0.id == id }) else { continue }
            let shortcut = try? old.stroke.value()
            if shortcut == nil && !old.key.isEmpty { continue }
            _ = bindings.change(row, shortcut: shortcut, when: names[Int(old.condition)])
        }
    }

    private struct Preview: Encodable {
        var error = ""
        var link = ""
        var query = ""
    }

    // A single stroke also matches chords starting with it. Conversely, a
    // proposed chord may be blocked by an already assigned single stroke.
    private func preview(_ edit: Change) throws -> Data {
        guard (262...265).contains(edit.command) else { throw AccountError.invalid }
        let proposed = try edit.stroke.value()
        let matches = bindings.rows.filter { row in
            if !sync && actions[row.id]?.syncOnly == true { return false }
            return row.shortcut?.conflicts(with: proposed) == true
        }
        var result = Preview()
        if let assigned = matches.first?.shortcut {
            let key = proposed.second == nil ? proposed : assigned
            result.query = ShortcutSearch.exactQuery(for: key)
            if key.second == nil && assigned.second != nil {
                result.link = "첫 키가 ‘\(key.label)’인 명령 \(matches.count)개 보기"
            } else {
                result.link = "‘\(key.label)’ 단축키를 사용하는 명령 \(matches.count)개 보기"
            }
        }
        do { _ = try changedBindings(edit) }
        catch let issue as BindingIssue { result.error = issue.detail }
        return try JSONEncoder().encode(result)
    }

    private func changedBindings(_ edit: Change) throws -> CommandBindings {
        var candidate = bindings
        if edit.command == 268 {
            candidate = CommandBindings(commands: commands, configurable: adjustable)
        } else {
            guard let index = Int(exactly: edit.index), candidate.rows.indices.contains(index) else {
                throw BindingIssue("명령을 다시 선택하세요.")
            }
            let row = candidate.rows[index]
            let error: String?
            switch edit.command {
            case 261: error = candidate.change(row, shortcut: row.shortcut, when: edit.expression)
            case 262...265:
                let key = try edit.stroke.value()
                error = candidate.change(row, shortcut: key, when: edit.expression, adding: edit.command >= 264)
            case 266: error = candidate.change(row, shortcut: nil, when: "")
            case 267: error = candidate.reset(row.id)
            default: throw AccountError.invalid
            }
            if let error { throw BindingIssue(error) }
        }
        return candidate
    }

    private func publish(_ next: CommandBindings, persist: Bool) throws {
        let engine = ShortcutResolver(next)
        var keys = [Key]()
        var native = [CommandStroke: String]()
        for (index, row) in next.rows.enumerated() {
            let command = actions[row.id]
            let fixed = !adjustable.contains(row.id)
            var menu: UInt64 = 0
            if let shortcut = engine.menu[row.id], row.shortcut == shortcut, row.when.isEmpty,
               !fixed, (sync || command?.syncOnly != true), shortcut.second == nil, let scalar = shortcut.key.unicodeScalars.first {
                let flags = shortcut.modifiers
                let mods: UInt64 = (flags.contains(.command) ? 1 : 0) | (flags.contains(.shift) ? 2 : 0)
                    | (flags.contains(.option) ? 4 : 0) | (flags.contains(.control) ? 8 : 0)
                let code = UInt64(scalar.value)
                menu = (code < 256 ? code : code << 16) | (mods << 8)
                native[shortcut.first] = row.id
            }
            keys.append(Key(op: command?.op ?? 0, a: command?.a ?? 0, index: UInt64(index), menu: menu,
                            label: row.shortcut?.label ?? "", exactQuery: row.shortcut.map(ShortcutSearch.exactQuery) ?? "",
                            expression: row.when, title: row.title, id: row.id, category: row.category,
                            custom: row.isUserBinding, reset: next.isCustomized(row.id), fixed: fixed))
        }
        let bytes = try JSONEncoder().encode(Page(revision: revision + 1, recovered: next.recovered, keys: keys))
        if persist {
            // Never overwrite rules for commands not yet available in this target.
            let data = try next.encoded() ?? PropertyListEncoder().encode([[String: String]]())
            defaults?.set(data, forKey: storage)
        }
        page = bytes
        bindings = next
        resolver = engine
        direct = native
        revision += 1
    }

    private func resolve(_ event: ShortcutEvent, isPrivate: Bool) -> [UInt64] {
        guard let shortcut = try? event.stroke.value() else { return [] }
        let id: String?
        switch resolver.resolve(shortcut.first, context: event.context(isPrivate: isPrivate)) {
        case .single(let owner): id = shortcut.second == nil ? owner : nil
        case .chord(let options):
            guard let second = shortcut.second else { return [0, 1] }
            id = options[second]
        case nil: id = shortcut.second == nil ? direct[shortcut.first] : nil
        }
        guard let id, let command = actions[id], command.fixed == nil, sync || !command.syncOnly else { return [] }
        return [command.op, command.a]
    }
}
