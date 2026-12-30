import Foundation

extension WorkspaceEntry {
    var desktopExplorerKind: UInt64 {
        switch kind {
        case .document: 1
        case .folder: 2
        case .file: 3
        }
    }
}

struct DesktopExplorerItem: Codable {
    let id: UInt64
    let parent: UInt64
    let kind: UInt64
    let name: String
    var personal: Bool?
    var heading: String? = ""
    var excerpt: String?

    init(_ item: WorkspaceEntry, number: (String) -> UInt64) {
        id = number(item.id)
        parent = item.parent.map(number) ?? 0
        kind = item.desktopExplorerKind
        name = item.name
        personal = item.isPrivateEntry
    }

    // A retained tab from another space is not an active explorer item.
    init(id: UInt64, name: String, visibility: WorkspaceEntry.Visibility = .workspace) {
        self.id = id
        parent = .max
        kind = 1
        self.name = name
        personal = visibility != .workspace
    }

    static func ordered(_ lhs: WorkspaceEntry, _ rhs: WorkspaceEntry) -> Bool {
        if (lhs.kind == .folder) != (rhs.kind == .folder) { return lhs.kind == .folder }
        let order = lhs.name.localizedStandardCompare(rhs.name)
        return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
    }
}

struct DesktopSpace: Encodable {
    let id: UInt64
    let organization: UInt64
    let group: String
    let name: String
    let canTransfer: Bool
    let canOrganize: Bool
    let personal: Bool
    let shared: Bool

    static func allowsOrganizing(_ choice: WorkspaceChoice, group: AccountOrganization) -> Bool {
        let access = choice.remote?.access ?? choice.copy?.access
        return choice.organizationID == group.id && group.allowsWorkspace(access)
            && access?.canOrganize != false && access?.documentID == nil && choice.copy?.isRecovery != true
            && (choice.copy?.remoteID != nil || choice.remote?.published == true)
    }

    static func allowsTransfer(_ choice: WorkspaceChoice, group: AccountOrganization) -> Bool {
        group.role != "guest" && allowsOrganizing(choice, group: group)
    }
}

extension DesktopService {
    func spaceNumber(_ uuid: String) -> UInt64 {
        sidebarSpaces.spaceNumber(uuid, service: self)
    }

    func spaceCatalog() -> (active: UInt64, starterCompany: UInt64, rows: [DesktopSpace]) {
        guard let library, let opened, library.api == api else { return (0, 0, []) }
        let profile = library.profile
        let groups = Dictionary(grouping: library.choices, by: \.organizationID)
        var rows = [DesktopSpace]()
        var active: UInt64 = 0
        var starterCompany: UInt64 = 0
        var openingDefault = false
        for group in profile.organizations {
            let title = profile.organizationTitle(group)
            let personal = group.id == profile.personalOrganizationID
            let organization = spaceNumber(group.id)
            guard let choices = groups[group.id] else {
                let notice = library.offline ? "저장된 워크스페이스가 없습니다." : "워크스페이스가 없습니다."
                rows.append(DesktopSpace(id: 0, organization: organization, group: title, name: notice,
                                         canTransfer: false, canOrganize: false, personal: personal, shared: false))
                continue
            }
            for choice in choices {
                let access = choice.remote?.access ?? choice.copy?.access
                let id = spaceNumber(choice.id)
                if choice.copy?.matches(opened) == true {
                    active = id
                    openingDefault = personal && choice.isDefault
                }
                if !personal && choice.id == library.starterCompanyID { starterCompany = id }
                let canOrganize = DesktopSpace.allowsOrganizing(choice, group: group)
                let allowed = !paused && !library.offline && DesktopSpace.allowsTransfer(choice, group: group)
                rows.append(DesktopSpace(id: id, organization: organization, group: title,
                                         name: choice.name, canTransfer: allowed, canOrganize: canOrganize,
                                         personal: personal, shared: access?.isDirectShare == true))
            }
        }
        return (active, openingDefault ? starterCompany : 0, rows)
    }

    func sidebarChoice(_ handle: UInt64, library: WorkspaceLibrary, transfer: Bool = false) throws -> WorkspaceChoice {
        guard self.library === library, api == library.api, handle != 0,
              let choice = library.choices.first(where: { sidebarSpaces.spaces[$0.id] == handle }),
              choice.copy?.isRecovery != true,
              let group = library.profile.organizationsByID[choice.organizationID],
              group.allowsWorkspace(choice.remote?.access ?? choice.copy?.access) else {
            throw AccountError.notFound
        }
        if transfer {
            guard !library.offline, !paused, DesktopSpace.allowsTransfer(choice, group: group) else {
                throw AccountError.rejected(403)
            }
        }
        return choice
    }
}

// A preview can be cancelled independently in each window. Numeric handles remain
// stable across refreshes of the same space, including a newly committed transfer.
@MainActor
final class DesktopSpaces {
    struct Key: Hashable {
        let window: UInt64
        let space: UInt64
    }

    private struct Response: Encodable {
        let pending: Bool
        var entries = [DesktopExplorerItem]()
    }

    final class Job {
        fileprivate var task: Task<Void, Never>?
        fileprivate var result: Result<Data, Error>?
        fileprivate var snapshot = [UInt64: WorkspaceEntry]()
    }

    private var jobs = [Key: Job]()
    private var numbers = [UInt64: [String: UInt64]]()
    private(set) var spaces = [String: UInt64]()

    func spaceNumber(_ uuid: String, service: DesktopService) -> UInt64 {
        if let id = spaces[uuid] { return id }
        let id = service.issueID()
        spaces[uuid] = id
        return id
    }

    func reset(keepingIDs: Bool = false) {
        for job in jobs.values { job.task?.cancel() }
        jobs.removeAll()
        if keepingIDs { return }
        spaces.removeAll()
        numbers.removeAll()
    }

    func cancel(_ key: Key) {
        if key.space == 0 {
            for current in jobs.keys where current.window == key.window {
                jobs.removeValue(forKey: current)?.task?.cancel()
            }
        } else {
            jobs.removeValue(forKey: key)?.task?.cancel()
        }
    }

    func number(_ id: String, space: UInt64, service: DesktopService) -> UInt64 {
        if let handle = numbers[space]?[id] { return handle }
        let handle = service.issueID()
        numbers[space, default: [:]][id] = handle
        return handle
    }

    func captured(_ id: UInt64, space: UInt64, window: UInt64) throws -> WorkspaceEntry {
        guard let item = jobs[Key(window: window, space: space)]?.snapshot[id] else {
            throw AccountError.transfer("changed")
        }
        return item
    }

    func begin(_ key: Key) -> Job {
        cancel(key)
        let job = Job()
        jobs[key] = job
        return job
    }

    func start(_ key: Key, service: DesktopService, choice: WorkspaceChoice, library: WorkspaceLibrary) {
        let job = begin(key)
        job.task = Task { [weak job] in
            do {
                try Task.checkCancellation()
                let space = choice.copy.flatMap { service.background[$0.localID] }
                try space?.validate(in: library)
                let entries = try await library.previewEntries(choice, opened: space?.workspace.store)
                try Task.checkCancellation()
                guard let job else { return }
                _ = try service.sidebarChoice(key.space, library: library)
                try finish(key, job: job, entries: entries, service: service)
            } catch {
                job?.result = .failure(error)
            }
            job?.task = nil
        }
    }

    func finish(_ key: Key, job: Job, entries: [WorkspaceEntry], service: DesktopService) throws {
        guard jobs[key] === job else { throw CancellationError() }
        guard entries.count <= SyncOperation.maxEntries else { throw SyncFailure.size }
        var response = Response(pending: false)
        let ordered = WorkspaceStore.welcomeOrder(entries) ?? entries.sorted(by: DesktopExplorerItem.ordered)
        for entry in ordered {
            let item = DesktopExplorerItem(entry) { number($0, space: key.space, service: service) }
            response.entries.append(item)
            job.snapshot[item.id] = entry
        }
        job.result = .success(try JSONEncoder().encode(response))
    }

    func poll(_ key: Key) throws -> Data {
        guard let job = jobs[key] else { throw AccountError.notFound }
        if let result = job.result { return try result.get() }
        return try JSONEncoder().encode(Response(pending: true))
    }
}

extension DesktopService {
    func spacePreview(_ op: UInt64, space: UInt64, window: UInt64) throws -> Data {
        let key = DesktopSpaces.Key(window: window, space: space)
        if op == 646 {
            sidebarSpaces.cancel(key)
            return Data()
        }
        _ = try requireStore()
        guard let library, let opened else { throw AccountError.authentication }
        let choice = try sidebarChoice(space, library: library)
        guard choice.copy?.matches(opened) != true else { throw WorkspaceStoreError.invalidEntry }
        if op == 644 {
            sidebarSpaces.start(key, service: self, choice: choice, library: library)
        }
        return try sidebarSpaces.poll(key)
    }
}
