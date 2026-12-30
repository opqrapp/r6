import Foundation

@MainActor
struct DesktopTransfer {
    struct Selection {
        let root: WorkspaceEntry
        let document: UInt64
        let destination: WorkspaceChoice
        let move: Bool
        var origin: WorkspaceChoice?
        var folder: WorkspaceEntry?
        var choseFolder = false
        var companions = [WorkspaceEntry]()
        var fromDrop = false
        var including = [WorkspaceEntry]()
    }

    struct Review {
        let selection: Selection
        let plan: TransferPlan
        let key: UInt64
        let title: String
    }

    var choices = [UInt64: Selection]()
    var review: Review?
}

extension DesktopService {
    func transferPanel(_ request: DesktopRequest, document: UInt64,
                       borrowed: (source: OpenWorkspace, target: OpenWorkspace)? = nil) async throws -> PanelResult {
        guard request.panel == 10, (188...191).contains(request.command),
              let library, !library.offline, let active = opened else { throw SyncFailure.busy }
        _ = try requireStore()
        let move = request.command == 189 || request.command == 191
        let selection: DesktopTransfer.Selection
        let review: DesktopTransfer.Review?
        if request.command >= 190 {
            guard let choice = transfer.choices[request.target] else {
                guard !paused else { throw SyncFailure.busy }
                _ = try requireStore(organize: true)
                let root = try entry(request.target)
                let rows = try transferTargets(root, move: move, document: document, library: library, source: active)
                return PanelResult(rows: rows)
            }
            selection = choice
            review = nil
        } else {
            guard let current = transfer.review, current.key == request.target,
                  current.plan.preview?.approval != "pending" else { throw AccountError.transfer("changed") }
            guard request.text == current.plan.verb else { throw WorkspaceIssue("확인 문구를 다시 입력하세요.") }
            selection = current.selection
            review = current
        }
        guard selection.document == document, selection.move == move else { throw AccountError.transfer("changed") }
        transfer = DesktopTransfer()
        let destination = selection.destination
        try await verifyTransferAccess(selection.origin?.id ?? active.binding.workspace, library: library)
        try await verifyTransferAccess(destination.id, library: library)
        try Task.checkCancellation()
        guard self.library === library, opened?.store === active.store else { throw AccountError.authentication }
        let source: OpenWorkspace
        let target: OpenWorkspace
        if let borrowed {
            source = borrowed.source
            target = borrowed.target
        } else {
            if let origin = selection.origin { source = try await workspaceForTabs(origin, library: library) }
            else { source = active }
            if destination.copy?.matches(active) == true { target = active }
            else { target = try await workspaceForTabs(destination, library: library) }
        }
        let context = TransferContext(owner: active.store, origin: selection.origin, source: source, target: target,
                                      destination: destination, library: library)
        let title = try context.check(self)
        if let review {
            guard review.title == title else { throw AccountError.transfer("changed") }
            return try await context.commit(review.plan, service: self, title: title)
        }

        try await context.synchronize(self)
        if !selection.choseFolder {
            return try PanelResult(rows: folderChoices(selection, target: target.store))
        }
        var plan = try TransferPlan(source: source.store, target: target.store, root: selection.root, move: move,
                                    including: selection.companions + selection.including, folder: selection.folder)
        if let endpoint = try context.endpoint(for: source) {
            try context.sourceTabs(self)?.checkTransferEditors(plan.items)
            let proposal = try await context.propose(plan, endpoint: endpoint, service: self)
            let result = try await proposal.send(from: source.binding.workspace, api: library.api)
            try plan.prepare(proposal, result: result)
        }
        _ = try context.check(self, plan: plan)
        let scope = plan.scope(from: source.binding.account?.organizationID, to: destination.organizationID,
                               personal: library.profile.personalOrganizationID)
        return try presentReview(selection, plan: plan, title: title, scope: scope, source: source.store)
    }

    func presentReview(_ selection: DesktopTransfer.Selection, plan: TransferPlan, title: String,
                       scope: String, source: WorkspaceStore) throws -> PanelResult {
        guard source.id == plan.sourceID, selection.root == plan.root, selection.move == plan.move else {
            throw AccountError.transfer("changed")
        }
        let key = issueID()
        var rows = plan.rows(title: title, scope: scope, key: key)
        if plan.preview?.approval != "pending" && plan.preview?.approval != "approved" {
            let choices = try transferOptions(selection, plan: plan, source: source)
            rows.insert(contentsOf: choices, at: rows.count - 1)
        }
        transfer.review = DesktopTransfer.Review(selection: selection, plan: plan, key: key, title: title)
        return PanelResult(rows: rows)
    }

    private func option(_ selection: DesktopTransfer.Selection, _ label: String, _ detail: String) -> DesktopRow {
        let key = issueID()
        transfer.choices[key] = selection
        return DesktopRow(label, detail, op: selection.move ? 191 : 190, a: key)
    }

    private func folderChoices(_ selection: DesktopTransfer.Selection, target: WorkspaceStore) throws -> [DesktopRow] {
        var rows = [DesktopRow(selection.destination.name, "대상 컬렉션 선택")]
        var next = selection
        next.choseFolder = true
        rows.append(option(next, "최상위", selection.destination.name))
        let entries = try target.explorerEntries()
        let folders = entries.filter { $0.kind == .folder && !$0.isPrivateEntry }
        let index = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) })
        for folder in folders {
            var path = [folder.name]
            var current = folder
            while let id = current.parent {
                guard path.count <= folders.count, let parent = index[id] else { throw AccountError.invalid }
                path.append(parent.name)
                current = parent
            }
            next.folder = folder
            rows.append(option(next, path.reversed().joined(separator: " / "), "여기에 전송"))
        }
        return rows
    }

    private func transferOptions(_ selection: DesktopTransfer.Selection, plan: TransferPlan,
                                 source: WorkspaceStore) throws -> [DesktopRow] {
        var rows = [DesktopRow]()
        var shown = Set<String>()
        for linked in plan.items.flatMap({ plan.links[$0.id] ?? [] })
            where !linked.isDraft && linked.kind != .folder && shown.insert(linked.id).inserted {
            var next = selection
            next.including.append(linked)
            rows.append(option(next, "‘\(linked.name)’ 함께 \(plan.verb)", "연결 유지"))
        }
        for item in selection.including {
            var next = selection
            next.including.removeAll { $0.id == item.id }
            rows.append(option(next, "‘\(item.name)’ 제외", "추가한 항목"))
        }
        if selection.fromDrop { return rows }
        let selected = Set(plan.items.map(\.id))
        for item in try source.explorerEntries() where !item.isDraft && !selected.contains(item.id) {
            guard shown.insert(item.id).inserted else { continue }
            var next = selection
            next.including.append(item)
            rows.append(option(next, item.name, "전송할 항목에 추가"))
        }
        return rows
    }

    private func verifyTransferAccess(_ id: String, library: WorkspaceLibrary) async throws {
        let remote = try await library.verifiedWorkspace(id)
        guard let group = library.profile.organizationsByID[remote.organizationID], group.role != "guest",
              group.allowsWorkspace(remote.access), remote.documentID == nil, remote.access?.canOrganize != false,
              library.choices.contains(where: {
                  $0.id == id && $0.name == remote.name && $0.organizationID == group.id
              }) else { throw AccountError.rejected(403) }
    }

    private func transferTargets(_ root: WorkspaceEntry, move: Bool, document: UInt64,
                                 library: WorkspaceLibrary, source: OpenWorkspace) throws -> [DesktopRow] {
        transfer = DesktopTransfer()
        let items = try source.store.transferSelection([root])
        if move { try source.store.checkTransferRemoval(items) }
        let action = move ? "이동" : "복사"
        var rows = [DesktopRow(root.name, "\(items.count)개 항목을 \(action)할 워크스페이스를 선택하세요.")]
        let profile = library.profile
        let groups = profile.organizationsByID
        for choice in library.choices where choice.id != source.binding.workspace {
            guard let group = groups[choice.organizationID],
                  DesktopSpace.allowsTransfer(choice, group: group) else { continue }
            let key = issueID()
            transfer.choices[key] = .init(root: root, document: document, destination: choice, move: move)
            rows.append(DesktopRow(choice.name, profile.organizationTitle(group), op: move ? 191 : 190, a: key))
        }
        if rows.count == 1 { rows.append(DesktopRow("선택할 수 있는 다른 워크스페이스가 없습니다.")) }
        return rows
    }
}
