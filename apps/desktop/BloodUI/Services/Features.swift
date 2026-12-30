import Foundation

struct DesktopRow: Encodable {
    let title: String
    let detail: String
    let op: UInt64
    let a: UInt64
    let b: UInt64
    var branch: UInt64?

    init(_ title: String, _ detail: String = "", op: UInt64 = 0, a: UInt64 = 0, b: UInt64 = 0) {
        self.title = title
        self.detail = detail
        self.op = op
        self.a = a
        self.b = b
    }
}

struct DesktopRequest: Decodable {
    let panel, command, target: UInt64
    let text: String
    var ranges: [DesktopCommentRange]? = nil
    var window: UInt64? = nil
}

struct PanelResult: Encodable {
    var rows: [DesktopRow]
    var pending = false
    var switched = false
    var jump: UInt64 = 0
    var line: UInt64 = 0
    var start: UInt64 = 0
    var length: UInt64 = 0
    var thread: UInt64 = 0
    var openedFile: UInt64 = 0
    var activatedItem: UInt64 = 0
    var transferredFrom: UInt64 = 0
    var transferredSpace: UInt64 = 0
    var transferred = [UInt64]()

    func data() throws -> Data { try JSONEncoder().encode(self) }
}

// The session is checked at delivery as well as at invocation. A late response
// must not replace the panel of another document or another account.
@MainActor
private final class PanelOperation {
    static let shared = PanelOperation()
    var task: Task<Void, Never>?
    var result: PanelResult?
    var panel: UInt64 = 0
    var document: UInt64 = 0
    var changing = false
    var generation = UUID()

    func cancel() {
        generation = UUID()
        task?.cancel()
        task = nil
        result = nil
        changing = false
    }

    func poll(document: UInt64, panel: UInt64) throws -> Data {
        guard let result else { return Data() }
        self.result = nil
        changing = false
        if result.switched || self.document == document && self.panel == panel { return try result.data() }
        return try PanelResult(rows: []).data()
    }

    func run(_ service: DesktopService, request: DesktopRequest, document: UInt64) throws -> Data {
        if changing { throw WorkspaceIssue("진행 중인 요청을 먼저 완료해 주세요.") }
        generation = UUID()
        task?.cancel()
        task = nil
        result = nil
        self.panel = request.panel
        self.document = document
        if panel == 3, let local = try service.openLocalFind(request) { return try local.data() }
        if panel == 7 || panel == 5 {
            let rows = try service.discussion(panel: panel, document: document, command: request.command,
                                              target: request.target, text: request.text, ranges: request.ranges)
            return try PanelResult(rows: rows).data()
        }
        guard let library = service.library, let space = service.opened else { throw AccountError.authentication }
        // Report name errors before the network request. Revalidate after refreshing access.
        if panel == 10 && request.command == 540 {
            guard let target = service.tabs.administration.actions[request.target], target.command == 540 else {
                throw WorkspaceIssue("워크스페이스를 만들 조직을 다시 선택하세요.")
            }
            try target.validate(profile: library.profile, choices: library.choices, trash: library.trash,
                                name: request.text, document: document)
        }
        changing = request.command != 0
        task = Task { [generation] in
            do {
                let value = try await service.panelRows(request, document: document, library: library, space: space)
                try Task.checkCancellation()
                guard self.generation == generation else { return }
                guard service.api == library.api else { throw AccountError.authentication }
                result = value
            } catch {
                guard self.generation == generation else { return }
                result = PanelResult(rows: [DesktopRow("요청을 완료하지 못했습니다.", error.localizedDescription),
                                            DesktopRow("다시 읽기", op: 146)])
            }
            task = nil
        }
        return try PanelResult(rows: [DesktopRow("불러오는 중…")], pending: true).data()
    }
}

extension DesktopService {
    func cancelPanels() { PanelOperation.shared.cancel() }

    func feature(_ op: UInt64, id: UInt64, parent: UInt64, data: Data) throws -> Data {
        switch op {
        #if R6_RELEASE
        case 25: return try desktopUpdateRows(id)
        #endif
        case 27: return try copyLink(document: id, row: parent)
        case 28: return try updatePresence(id, data: data)
        case 652:
            guard let library, !library.offline else { throw WorkspaceIssue("인터넷에 연결한 뒤 다시 시도하세요.") }
            let rows = try tabs.administration.creationChoices(profile: library.profile, document: id,
                                                               issue: issueID)
            return try PanelResult(rows: rows).data()
        case 20:
            let query = try JSONDecoder().decode(DesktopRequest.self, from: data)
            return try PanelOperation.shared.run(self, request: query, document: id)
        case 21: return try PanelOperation.shared.poll(document: id, panel: parent)
        case 23, 24: return try preferences(save: op == 24, document: id, data: data)
        default: throw WorkspaceStoreError.invalidEntry
        }
    }

    private func preferences(save: Bool, document: UInt64, data: Data) throws -> Data {
        let store = try requireStore()
        #if R6_BLOOD_TESTS
        let defaults = UserDefaults(suiteName: "r6.desktop-tests." + store.id)!
        #else
        let defaults = UserDefaults.standard
        #endif
        let key = "r6.blood.desktop." + store.id
        let lists = ["favorites", "collapsed"]
        let fontKey = "r6.editor.font"
        if save {
            guard data.count < 1 << 20, var json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { throw WorkspaceStoreError.invalidEntry }
            let entries = try store.explorerEntries()
            let keys = Dictionary(uniqueKeysWithValues: entries.map { (number($0.id), $0.id) })
            for name in lists {
                json[name] = (json[name] as? [UInt64] ?? []).compactMap { keys[$0] }
            }
            let handles = json["opened"] as? [UInt64] ?? []
            guard handles.count <= 128 else { throw WorkspaceStoreError.invalidEntry }
            // Preserve each tab slot, even if another device just removed its document.
            let opened = handles.map { keys[$0] ?? "" }
            json["opened"] = opened
            var revisions = [String: Int64]()
            for uuid in opened { revisions[uuid] = documents[uuid]?.revision }
            json["locationRevisions"] = revisions
            if let uuid = keys[document] {
                defaults.set(uuid, forKey: "r6.document." + store.id)
                selected = document
            }
            if let size = json["font"] as? Int, (12...24).contains(size) {
                let family = json["family"] as? String ?? ""
                var setting: [String: Any] = ["size": size]
                if !family.isEmpty { setting["family"] = family }
                if size == 18 && family.isEmpty { defaults.removeObject(forKey: fontKey) }
                else { defaults.set(setting, forKey: fontKey) }
            }
            if let rules = json["replacements"] {
                defaults.set(try JSONSerialization.data(withJSONObject: rules), forKey: "r6.editor.inputReplacements")
            }
            defaults.set(try JSONSerialization.data(withJSONObject: json), forKey: key)
            return Data()
        }
        var json = try defaults.data(forKey: key).flatMap {
            try JSONSerialization.jsonObject(with: $0) as? [String: Any]
        } ?? [:]
        if let font = defaults.dictionary(forKey: fontKey), let size = font["size"] as? Int {
            json["font"] = size
            json["family"] = font["family"] as? String ?? ""
        } else if json["family"] != nil {
            json["font"] = 18
            json["family"] = ""
        }
        if let rules = defaults.data(forKey: "r6.editor.inputReplacements"),
           let value = try? JSONSerialization.jsonObject(with: rules) { json["replacements"] = value }
        let entries = try store.explorerEntries()
        let available = Set(entries.map(\.id))
        let revisions = Dictionary(uniqueKeysWithValues: entries.filter { $0.kind == .document }
            .map { ($0.id, $0.revision) })
        let opened = json["opened"] as? [String] ?? []
        let saved = json.removeValue(forKey: "locationRevisions") as? [String: Int64] ?? [:]
        json["opened"] = opened.map { revisions[$0] == nil ? 0 : number($0) }
        if var archive = json["archive"] as? [String: Any],
           let locations = archive["locations"] as? [[String: Any]] {
            archive["locations"] = locations.filter { location in
                guard let slot = location["slot"] as? Int, opened.indices.contains(slot),
                      let revision = revisions[opened[slot]] else { return false }
                return saved[opened[slot]] == revision
            }
            json["archive"] = archive
        }
        for name in lists {
            json[name] = (json[name] as? [String] ?? []).filter { available.contains($0) }.map(number)
        }
        return try JSONSerialization.data(withJSONObject: json)
    }
}

@MainActor
@_cdecl("dp_outline_path")
func desktopOutlinePath(_ path: UnsafePointer<UInt8>, _ length: Int) -> Bool {
    guard let name = String(bytes: UnsafeBufferPointer(start: path, count: length), encoding: .utf8),
          name.hasPrefix("/"), !name.utf8.contains(0) else { return false }
    let url = URL(fileURLWithPath: name)
    return url.pathExtension.lowercased() == "r6" && (try? WorktreeProfile.checkFile(url)) != nil
}
