import Foundation

@MainActor
final class WorkspaceAdministration {
    struct Target {
        let command: UInt64
        let document: UInt64
        let group: AccountOrganization
        let workspace: AccountWorkspace?

        func validate(profile: AccountProfile, choices: [WorkspaceChoice], trash: [AccountWorkspace],
                      name: String, document: UInt64) throws {
            guard self.document == document, profile.managedOrganization(group.id) == group else {
                throw WorkspaceIssue("조직 또는 권한이 바뀌었습니다. 목록을 새로 고쳐 주세요.")
            }
            if command == 540 || command == 541 {
                guard WorkspaceLibrary.isValidName(name) else { throw WorkspaceIssue("워크스페이스 이름을 확인하세요.") }
                let key = name.workspaceNameKey
                let duplicate = choices.contains {
                    $0.organizationID == group.id && $0.id != workspace?.id && $0.name.workspaceNameKey == key
                }
                guard !duplicate, !trash.contains(where: { $0.organizationID == group.id && $0.name.workspaceNameKey == key })
                else { throw WorkspaceIssue("조직 또는 휴지통에 같은 이름의 공간이 있습니다.") }
            }
            if command == 540, workspace == nil { return }
            guard let workspace, workspace.organizationID == group.id, workspace.canManage == true,
                  workspace.revision != nil, workspace.documentID == nil else { throw AccountError.rejected(403) }
            if command == 543 {
                guard workspace.deleted == true, trash.contains(workspace), name == "복원" else {
                    throw WorkspaceIssue("휴지통을 확인한 후 ‘복원’을 입력하세요.")
                }
                return
            }
            guard let choice = choices.first(where: { $0.remote == workspace }), workspace.deleted != true else {
                throw WorkspaceIssue("워크스페이스가 변경되었습니다. 목록을 새로 고쳐 주세요.")
            }
            if command == 541 { return }
            guard command == 542, !choice.isDefault, workspace.isDefault != true else {
                throw WorkspaceIssue("기본 워크스페이스는 휴지통으로 옮길 수 없습니다.")
            }
            guard name == "휴지통" else { throw WorkspaceIssue("이동하려면 ‘휴지통’을 입력하세요.") }
        }
    }

    var actions = [UInt64: Target]()

    func creationChoices(profile: AccountProfile, document: UInt64,
                         issue: () -> UInt64) throws -> [DesktopRow] {
        // Retain valid targets when a popover is suspended. Other admin actions stay intact.
        var reusable = [String: UInt64]()
        for (key, target) in actions where target.command == 540 {
            if target.document == document && profile.managedOrganization(target.group.id) == target.group {
                reusable[target.group.id] = key
            } else {
                actions.removeValue(forKey: key)
            }
        }
        var rows = [DesktopRow]()
        for group in profile.organizations where group.role == "admin" {
            let key = reusable[group.id] ?? issue()
            actions[key] = Target(command: 540, document: document, group: group, workspace: nil)
            let personal = group.id == profile.personalOrganizationID
            rows.append(DesktopRow(profile.organizationTitle(group), op: 546, a: key, b: personal ? 1 : 2))
        }
        guard !rows.isEmpty else { throw WorkspaceIssue("워크스페이스를 만들 수 있는 조직이 없습니다.") }
        return rows
    }

    // Include recovery copies. Hold every package lease until the server
    // acknowledges the revision so a writer cannot race the outbox checks.
    func checkedCopies(of remote: AccountWorkspace, in library: WorkspaceLibrary,
                       live: [OpenWorkspace]) throws -> [WorkspaceLease] {
        for item in live {
            guard item.binding.workspace == remote.id, try WorkspaceStore.readBinding(item.store.db) == item.binding,
                  item.binding == (try library.binding(for: remote)) else { throw WorkspaceStoreError.conflict }
            try Self.checkUploaded(item.store)
        }
        var leases = [WorkspaceLease]()
        for copy in library.copies where copy.remoteID == remote.id {
            guard copy.isDefault != true else { throw WorkspaceIssue("기본 워크스페이스는 이동할 수 없습니다.") }
            try library.checkLocation(copy)
            if live.contains(where: { $0.store.url.path == copy.url.path && $0.store.id == copy.localID }) { continue }
            leases.append(try WorkspaceLease(url: copy.url))
            let store = try WorkspaceStore(url: copy.url, create: false)
            guard store.id == copy.localID, try WorkspaceStore.readBinding(store.db) == library.binding(for: remote)
            else { throw WorkspaceStoreError.conflict }
            try Self.checkUploaded(store)
        }
        return leases
    }

    static func checkUploaded(_ store: WorkspaceStore) throws {
        let pending = WorkspaceIssue("‘\(store.url.lastPathComponent)’에 미전송 변경이 있습니다. 동기화 후 다시 시도하세요.")
        guard !store.hasPendingWrite, try store.pendingSync() == nil, try CommentStore(store).pending() == nil else {
            throw pending
        }
        if try store.syncBinding() != nil, let drafts = try store.existingPrivateTabStore() {
            guard try drafts.draftFolder()?.pending != true, try drafts.pendingSavedDocuments().isEmpty,
                  try !drafts.privateTabVersions().values.contains(where: \.pendingClose) else { throw pending }
        }
    }
}

extension DesktopService {
    func workspaceRows(_ library: WorkspaceLibrary, document: UInt64, current: String) -> [DesktopRow] {
        let admin = tabs.administration
        let choices = library.choices
        admin.actions.removeAll(keepingCapacity: true)
        var rows = [DesktopRow("워크스페이스 새로 고침", library.offline ? "오프라인 · 저장된 사본" : "", op: 544)]
        for group in library.profile.organizations {
            let label = library.profile.organizationTitle(group)
            let canManage = !library.offline && library.profile.managedOrganization(group.id) != nil
            func key(_ op: UInt64, _ remote: AccountWorkspace? = nil) -> UInt64 {
                let key = issueID()
                admin.actions[key] = .init(command: op, document: document, group: group, workspace: remote)
                return key
            }
            rows.append(DesktopRow(label))
            if canManage {
                rows.append(DesktopRow("＋ \(label)에 새 공간", op: 540, a: key(540)))
            }
            for choice in choices where choice.organizationID == group.id {
                let selected = choice.id == current && (choice.copy == nil || choice.copy?.localID == opened?.store.id)
                let pending = choice.copy != nil && choice.copy?.remoteID == nil
                let available = choice.copy?.remoteID != nil || !library.offline && (pending || choice.remote?.published == true)
                let action = selected ? "현재 작업 공간" : pending ? "등록 다시 시도" : "열기"
                let detail = (choice.isDefault ? "기본 · " : "") + (available ? action : "오프라인")
                rows.append(DesktopRow(choice.name, detail, op: selected || !available ? 0 : 162, a: number(choice.id)))
                guard canManage, let remote = choice.remote, remote.canManage == true, remote.revision != nil,
                      remote.documentID == nil else { continue }
                rows.append(DesktopRow("이름 변경…", choice.name, op: 541, a: key(541, remote)))
                if !choice.isDefault && remote.isDefault != true {
                    rows.append(DesktopRow("‘\(choice.name)’ 휴지통으로 이동…", "모든 멤버의 문서와 첨부 이동",
                                           op: 542, a: key(542, remote)))
                }
            }
            guard canManage else { continue }
            for item in library.trash where item.organizationID == group.id && item.canManage == true && item.revision != nil {
                rows.append(DesktopRow("‘\(item.name)’ 복원…", "휴지통 · 조직의 접근 복원", op: 543, a: key(543, item)))
            }
        }
        return rows
    }

    func administerWorkspace(_ request: DesktopRequest, document: UInt64, library: WorkspaceLibrary,
                             space: OpenWorkspace) async throws -> PanelResult {
        let admin = tabs.administration
        let current = space.binding.workspace
        func check() throws {
            try Task.checkCancellation()
            guard self.library === library, tabs.administration === admin, api == library.api,
                  opened?.store === space.store, phase == .ready else { throw AccountError.authentication }
        }
        try check()
        if request.command == 145 {
            return try await downloadRecovery(request.text, library: library, origin: space)
        }
        if request.command == 0 || request.command == 544 {
            if request.command == 544 || library.available.isEmpty && !library.offline {
                try await library.refresh()
                try check()
                changed = true
            }
            return PanelResult(rows: workspaceRows(library, document: document, current: current))
        }
        guard let target = admin.actions[request.target],
              target.command == request.command else {
            throw WorkspaceIssue("워크스페이스 목록에서 다시 선택하세요.")
        }
        if target.command != 540 { admin.actions.removeValue(forKey: request.target) }
        try await library.refresh()
        try check()
        guard !library.offline else { throw WorkspaceIssue("서버에 연결된 상태에서 다시 시도하세요.") }
        let name = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        try target.validate(profile: library.profile, choices: library.choices, trash: library.trash,
                            name: name, document: document)
        if target.command == 540 {
            let next = try await library.create(name: name, organizationID: target.group.id)
            try check()
            admin.actions.removeValue(forKey: request.target)
            try activate(next, in: library)
            return PanelResult(rows: [], switched: true)
        }
        guard let remote = target.workspace else { throw WorkspaceStoreError.invalidEntry }
        switch target.command {
        case 541: try await library.rename(remote, to: name)
        case 542:
            return try await trashWorkspace(remote, library: library, current: space, target: target,
                                            document: document, confirmation: name)
        case 543: try await library.restore(remote)
        default: throw WorkspaceStoreError.invalidEntry
        }
        try check()
        changed = true
        return PanelResult(rows: workspaceRows(library, document: document, current: current))
    }
}
