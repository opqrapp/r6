import Foundation

extension DesktopService {
    // Row numbers belong to one loaded outline. Persist the same UUID-based
    // targets as WorkspaceNavigation, resolving the number again on each jump.
    func branchPins(_ op: UInt64, document: UInt64, row: UInt64) throws -> Data {
        let store = try requireStore()
        #if R6_BLOOD_TESTS
        let defaults = UserDefaults(suiteName: "r6.desktop-tests." + store.id)!
        #else
        let defaults = UserDefaults.standard
        #endif
        let navigation = WorkspaceNavigation(store: store, defaults: defaults)
        // Migrate Blood builds that stored only document IDs. WorkspaceNavigation
        // already owns row UUIDs and the user-defined mixed order.
        let migration = "r6.blood.pinMigration." + store.id
        if !defaults.bool(forKey: migration) {
            if let data = defaults.data(forKey: "r6.blood.desktop." + store.id),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let favorites = json["favorites"] as? [String] {
                let valid = Set(try store.explorerEntries().filter { $0.kind == .document }.map(\.id))
                for key in favorites where valid.contains(key) && !navigation.pins.contains(.document(key)) {
                    navigation.toggle(.document(key))
                }
            }
            defaults.set(true, forKey: migration)
        }
        func target(_ handle: UInt64) throws -> SidebarTarget {
            guard let key = tabs.keys[handle] else { throw WorkspaceStoreError.invalidEntry }
            if navigation.pins.contains(.branch(key)) { return .branch(key) }
            if navigation.pins.contains(.document(key)) { return .document(key) }
            throw WorkspaceStoreError.invalidEntry
        }
        switch op {
        case 69: break
        case 70:
            let item = try entry(document)
            guard let loaded = documents[item.id], item.revision == loaded.revision,
                  let key = loaded.content.ids[row],
                  try navigation.branchHeader(key)?.documentID == item.id else {
                throw WorkspaceStoreError.conflict
            }
            navigation.toggle(.branch(key))
        case 71:
            guard let key = tabs.keys[row], navigation.pins.contains(.branch(key)),
                  let header = try navigation.branchHeader(key) else {
                throw WorkspaceIssue("즐겨찾기에 추가한 가지를 찾을 수 없습니다.")
            }
            let target = number(header.documentID)
            let data = try openDocument(target, reload: false)
            guard let loaded = documents[header.documentID],
                  let line = try Outline(data: data).rows.first(where: { loaded.content.ids[$0.id] == key }) else {
                throw WorkspaceStoreError.conflict
            }
            return try JSONEncoder().encode([target, line.id])
        case 72:
            navigation.toggle(try target(row))
        case 73:
            let entry = try entry(row)
            guard entry.kind == .document else { throw WorkspaceStoreError.invalidEntry }
            navigation.toggle(.document(entry.id))
        case 74:
            let source = try target(row)
            let destination = try target(document)
            guard let index = navigation.pins.firstIndex(of: destination) else {
                throw WorkspaceStoreError.invalidEntry
            }
            navigation.move(source, to: index)
        default: throw WorkspaceStoreError.invalidEntry
        }
        let pins = try navigation.destinations(entries: store.explorerEntries())
        var branchRows = [String: [String: UInt64]]()
        let items = pins.map { pin -> DesktopRow in
            let key: String
            let command: UInt64
            switch pin.target {
            case .branch(let id): (key, command) = (id, 601)
            case .document(let id): (key, command) = (id, 607)
            }
            var item = DesktopRow(String(pin.title.prefix(200)), pin.path, op: command,
                                  a: pin.documentID.map(number) ?? 0, b: number(key))
            if command == 601, let owner = pin.documentID, let document = documents[owner] {
                if branchRows[owner] == nil, let tree = try? Outline(data: document.bytes) {
                    var links = [String: UInt64]()
                    for line in tree.rows {
                        if let id = document.content.ids[line.id] { links[id] = line.id }
                    }
                    branchRows[owner] = links
                }
                item.branch = branchRows[owner]?[key]
            }
            return item
        }
        return try JSONEncoder().encode(items)
    }
}
