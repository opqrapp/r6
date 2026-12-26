import Foundation

enum SidebarTarget: Hashable {
    case document(String)
    case branch(String)

    fileprivate var preference: String {
        switch self {
        case .document(let id): "document:" + id
        case .branch(let id): "branch:" + id
        }
    }

    fileprivate init?(preference: String) {
        let parts = preference.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, UUID(uuidString: String(parts[1])) != nil else { return nil }
        switch parts[0] {
        case "document": self = .document(String(parts[1]))
        case "branch": self = .branch(String(parts[1]))
        default: return nil
        }
    }
}

struct SidebarDestination: Equatable {
    let target: SidebarTarget
    let documentID: String?
    let title: String
    let path: String
    var pinSubtitle: String?
}

extension WorkspaceRow {
    var navigationTitle: String {
        let label = content.lazy.filter { $0.type != .style }.map { part in
            part.type == .text ? (part.text ?? "") : (part.caption ?? part.name ?? "첨부")
        }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        if label.isEmpty { return "빈 행" }
        guard content.first?.style == .code else { return label }
        return label.prefix { !$0.isNewline }.trimmingCharacters(in: .whitespaces)
    }
}

private extension Dictionary where Key == String, Value == WorkspaceEntry {
    func navigationPath(_ id: String?) -> String {
        var parts: [String] = []
        var parent = id
        while let key = parent, parts.count < count, let entry = self[key] {
            parts.append(entry.name)
            parent = entry.parent
        }
        return parts.reversed().joined(separator: "  ›  ")
    }

    func document(_ id: String) -> SidebarDestination? {
        guard let entry = self[id], entry.kind == .document else { return nil }
        return SidebarDestination(target: .document(id), documentID: id, title: entry.name,
                                  path: navigationPath(entry.parent))
    }
}

/// Pins keep the user's order. Recently opened documents are unique, newest first.
@MainActor
final class WorkspaceNavigation {
    private let store: WorkspaceStore
    private let defaults: UserDefaults
    private let pinKey: String
    private let recentKey: String
    private let recentLimit = 5
    private(set) var pins: [SidebarTarget]
    private(set) var recent: [String]

    private static func pinKey(_ id: String) -> String { "r6.pins." + id }

    static func isPinned(_ documentID: String, in copy: WorkspaceCopy?) -> Bool {
        guard let copy else { return false }
        let pins = UserDefaults.standard.stringArray(forKey: pinKey(copy.localID))
        return pins?.contains(SidebarTarget.document(documentID).preference) == true
    }

    init(store: WorkspaceStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        pinKey = Self.pinKey(store.id)
        recentKey = "r6.recent." + store.id
        var seen = Set<SidebarTarget>()
        let stored = defaults.stringArray(forKey: pinKey) ?? []
        pins = stored.compactMap(SidebarTarget.init(preference:)).filter { seen.insert($0).inserted }
        let visits = defaults.stringArray(forKey: recentKey) ?? []
        var visited = Set<String>()
        recent = Array(visits.filter { UUID(uuidString: $0) != nil && visited.insert($0).inserted }.prefix(recentLimit))
    }

    func visit(_ documentID: String) {
        guard recent.first != documentID else { return }
        recent.removeAll { $0 == documentID }
        recent.insert(documentID, at: 0)
        if recent.count > recentLimit { recent.removeLast() }
        assert(recent.first == documentID && recent.count <= recentLimit)
        defaults.set(recent, forKey: recentKey)
    }

    func toggle(_ target: SidebarTarget) {
        if let index = pins.firstIndex(of: target) {
            pins.remove(at: index)
        } else {
            pins.append(target)
        }
        storePins()
    }

    func move(_ target: SidebarTarget, to index: Int) {
        guard pins.indices.contains(index), let source = pins.firstIndex(of: target), source != index else { return }
        pins.remove(at: source)
        pins.insert(target, at: index)
        assert(pins[index] == target)
        storePins()
    }

    private func storePins() {
        assert(Set(pins).count == pins.count)
        defaults.set(pins.map(\.preference), forKey: pinKey)
    }

    func destinations(entries: [WorkspaceEntry]) throws -> [SidebarDestination] {
        guard !pins.isEmpty else { return [] }
        let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        return try pins.map { target in
            let missing = SidebarDestination(target: target, documentID: nil, title: "대상 없음", path: "")
            switch target {
            case .document(let id):
                return byID.document(id) ?? missing
            case .branch(let id):
                do {
                    guard let header = try store.branchHeader(id),
                          let document = byID[header.documentID], document.kind == .document else { return missing }
                    return SidebarDestination(target: target, documentID: header.documentID,
                                              title: header.row.navigationTitle, path: byID.navigationPath(document.id),
                                              pinSubtitle: document.name)
                } catch is DecodingError {
                    // An unreadable row must not block navigation to other documents.
                    return missing
                }
            }
        }
    }

    func results(_ query: String, entries: [WorkspaceEntry], pins: [SidebarDestination]) -> [SidebarDestination] {
        let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return recent.compactMap(byID.document) }

        let matches = pins.filter { $0.documentID != nil && $0.title.localizedStandardContains(term) }
        let shown = Set(matches.map(\.target))
        let documents = entries.filter {
            $0.kind == .document && !shown.contains(.document($0.id)) && $0.name.localizedStandardContains(term)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return matches + documents.compactMap { byID.document($0.id) }
    }
}
