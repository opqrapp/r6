import Foundation

// Only the reviewed snapshot may be committed. No package lease or credentials
// live in the panel while the user is deciding.
@MainActor
struct TransferPlan {
    let sourceID: String
    let destinationID: String
    let move: Bool
    let root: WorkspaceEntry
    let roots: [WorkspaceEntry]
    let folder: WorkspaceEntry?
    let folderPath: String
    let items: [WorkspaceEntry]
    let links: [String: [WorkspaceEntry]]
    var names: [String: String]
    private(set) var request: WorkspaceTransferRequest?
    private(set) var preview: WorkspaceTransferResult?

    var verb: String { move ? "이동" : "복사" }

    init(source: WorkspaceStore, target: WorkspaceStore, root: WorkspaceEntry, move: Bool,
         including: [WorkspaceEntry] = [], folder: WorkspaceEntry? = nil) throws {
        guard source.id != target.id else { throw WorkspaceStoreError.invalidEntry }
        self.sourceID = source.id
        self.destinationID = target.id
        self.move = move
        self.root = root
        self.folder = folder
        roots = [root] + including
        items = try source.transferSelection(roots)
        if move {
            try source.checkTransferRemoval(items)
        } else {
            let rootIDs = Set(roots.map(\.id))
            for item in items {
                try item.kind.validateCreation(atRoot: folder == nil && rootIDs.contains(item.id))
            }
        }
        links = try source.transferLinks(items)
        guard items.count + links.values.reduce(0, { $0 + $1.count }) <= 1024 else { throw SyncFailure.size }
        let entries = try target.explorerEntries()
        folderPath = try Self.path(folder, entries)
        names = Self.localNames(roots, folder, entries)
    }

    private static func path(_ folder: WorkspaceEntry?, _ entries: [WorkspaceEntry]) throws -> String {
        guard let folder else { return "최상위" }
        let index = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        guard folder.kind == .folder, !folder.isPrivateEntry, index[folder.id] == folder else {
            throw AccountError.transfer("changed")
        }
        return index.navigationPath(folder.id)
    }

    private static func localNames(_ roots: [WorkspaceEntry], _ folder: WorkspaceEntry?,
                                   _ entries: [WorkspaceEntry]) -> [String: String] {
        var siblings = entries.filter { $0.parent == folder?.id }
        var names = [String: String]()
        for item in roots {
            let name = availableName(item, siblings)
            names[item.id] = name
            siblings.append(WorkspaceEntry(id: item.id, parent: folder?.id, name: name, kind: item.kind))
        }
        return names
    }

    private static func availableName(_ root: WorkspaceEntry, _ siblings: [WorkspaceEntry]) -> String {
        guard siblings.contains(where: { $0.name.workspaceNameKey == root.name.workspaceNameKey }) else {
            return root.name
        }
        let ext = root.kind == .file ? (root.name as NSString).pathExtension : ""
        let suffix = ext.isEmpty ? "" : "." + ext
        var stem = String(root.name.dropLast(suffix.count))
        let used = Set(siblings.filter { $0.name.hasSuffix(suffix) }
            .map { String($0.name.dropLast(suffix.count)).workspaceNameKey })
        if root.isPrivateEntry {
            let reserved = " 복사 \(used.count + 1)".utf8.count
            while stem.utf8.count + reserved > 1024 { stem.removeLast() }
        }
        return WorkspaceStore.availableName(stem + " 복사", excluding: used) + suffix
    }

    mutating func prepare(_ proposed: WorkspaceTransferRequest, result: WorkspaceTransferResult) throws {
        guard proposed.parent == folder?.id, proposed.entries.sorted() == roots.map(\.id).sorted(),
              Set(result.ids.keys) == Set(items.map(\.id)), !result.sourceRetained,
              (result.externalLinks > 0) == !links.isEmpty,
              [nil, "required", "pending", "approved"].contains(result.approval),
              result.approval != "pending" || result.approvalID != nil else {
            throw AccountError.transfer("changed")
        }
        var confirmation = proposed
        confirmation.token = result.token
        confirmation.preview = false
        if result.approval == "required" { confirmation.approval = "request" }
        names = result.names
        request = confirmation
        preview = result
    }

    func check(_ source: WorkspaceStore, _ target: WorkspaceStore) throws {
        guard source.id == sourceID, target.id == destinationID,
              !source.hasPendingWrite, !target.hasPendingWrite,
              try source.transferSelection(roots) == items, try source.transferLinks(items) == links else {
            throw AccountError.transfer("changed")
        }
        if move { try source.checkTransferRemoval(items) }
        let entries = try target.explorerEntries()
        guard try Self.path(folder, entries) == folderPath else { throw AccountError.transfer("changed") }
        if let request {
            guard try source.syncCursor() == request.sourceSeq, try target.syncCursor() == request.destinationSeq,
                  try source.pendingSync() == nil, try target.pendingSync() == nil else {
                throw AccountError.transfer("changed")
            }
            for (id, version) in request.private {
                let ledger = try source.privateTabStore().privateTabVersion(id)
                guard !ledger.pendingClose, ledger.remote == version else { throw PrivateTabSyncError.changed }
            }
        } else {
            guard Self.localNames(roots, folder, entries) == names else {
                throw AccountError.transfer("changed")
            }
        }
    }

    @discardableResult
    func commitLocal(_ source: WorkspaceStore, _ target: WorkspaceStore) throws -> [String: String] {
        guard request == nil else { throw AccountError.invalid }
        try check(source, target)
        return try source.transferEntries(items, to: target, parent: folder?.id, names: names, move: move)
    }

    func scope(from: String?, to: String, personal: String) -> String {
        if from == to && preview?.sourceShared != true { return "공유 범위가 같아요" }
        if to == personal { return move ? "현재 나만 볼 수 있어요" : "사본은 현재 나만 볼 수 있어요" }
        return move ? "팀 전원이 편집할 수 있어요" : "팀 전원이 사본을 편집할 수 있어요"
    }

    func rows(title: String, scope: String, key: UInt64) -> [DesktopRow] {
        let title = title + "  ›  " + folderPath
        var rows = [DesktopRow(title, scope)]
        for item in items {
            let title = names[item.id] ?? item.name
            let detail = title == item.name ? "" : "새 이름 · " + title
            rows.append(DesktopRow(item.name, detail, b: item.desktopExplorerKind))
            for linked in links[item.id] ?? [] {
                let prefix = move ? "" : "사본에서 "
                let type = linked.kind == .document ? "페이지" : "파일"
                rows.append(DesktopRow("\(prefix)‘\(linked.name)’ \(type) 링크가 끊겨요.", item.name, b: 4))
            }
        }
        if preview?.approval == "pending" {
            rows.append(DesktopRow("관리자 승인 대기 중", "승인 후 다시 시도하세요."))
        } else {
            let impact = move ? "원본이 제거됩니다." : "원본은 유지됩니다."
            let label = request?.approval == "request" ? verb + " 승인 요청" : "\(roots.count)개 \(verb)"
            rows.append(DesktopRow(label, impact, op: move ? 189 : 188, a: key))
        }
        return rows
    }
}
