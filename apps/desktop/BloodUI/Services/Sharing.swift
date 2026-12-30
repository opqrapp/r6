import Foundation

struct DesktopGrant {
    let scope: ShareScope
    let member: ShareMember
}

extension DesktopService {
    func sharing(_ request: DesktopRequest, item: WorkspaceEntry, space: OpenWorkspace,
                 library: WorkspaceLibrary) async throws -> PanelResult {
        let api = library.api
        let whole = [236, 237, 238].contains(request.command)
        let editing = [231, 232].contains(request.command)
        var scope = ShareScope(workspace: space.binding.workspace, document: whole ? nil : item.id)
        let grant = grants[request.target]
        if editing, let grant { scope = grant.scope }
        guard scope.workspace == space.binding.workspace, scope.document == nil || scope.document == item.id
        else { throw WorkspaceStoreError.conflict }
        var members = try await api.members(in: scope)
        try Task.checkCancellation()
        guard self.library === library, self.api == api, opened?.store === space.store,
              try entry(number(item.id)) == item else { throw WorkspaceStoreError.conflict }
        if editing {
            guard let member = grant?.member, members.contains(member), !member.readOnly,
                  request.text == member.email, member.userID != api.userID else {
                throw WorkspaceIssue("대상 이메일과 현재 권한을 확인하세요.")
            }
            _ = try requireStore(organize: true)
            if request.command == 231 {
                members = try await api.remove(member, from: scope)
            } else {
                let next: CollaborationRole = member.role == .viewer ? .editor : .viewer
                members = try await api.share(scope, with: member.email, as: next, existing: member.userID)
            }
        } else if [152, 161, 237, 238].contains(request.command) {
            guard request.target == number(item.id) else { throw WorkspaceStoreError.conflict }
            _ = try requireStore(organize: true)
            let email = try AccountAPI.invitationEmail(request.text)
            guard !members.contains(where: { $0.email.lowercased() == email.lowercased() }) else {
                throw WorkspaceIssue("기존 멤버의 권한은 목록에서 변경하세요.")
            }
            let role: CollaborationRole = [152, 237].contains(request.command) ? .viewer : .editor
            members = try await api.share(scope, with: email, as: role)
        }
        try Task.checkCancellation()
        guard self.library === library, opened?.store === space.store else { throw AccountError.authentication }
        let all = scope.document == nil
        let name = all ? space.store.name : item.name
        let doc = number(item.id)
        grants.removeAll()
        var rows = [DesktopRow(name, all ? "워크스페이스 전체 공유" : "문서 공유"),
                    DesktopRow(all ? "문서 공유 보기" : "워크스페이스 전체 공유 보기", op: all ? 146 : 236, a: doc)]
        if !all { rows.append(DesktopRow("문서 링크 복사", "현재 권한 유지", op: 234, a: doc)) }
        let allowed = (try? requireStore(organize: true)) != nil
        if allowed {
            rows.append(DesktopRow("보기 권한으로 공유…", name, op: all ? 237 : 152, a: doc))
            rows.append(DesktopRow("편집 권한으로 공유…", name, op: all ? 238 : 161, a: doc))
        }
        for member in members {
            rows.append(DesktopRow(member.email, member.role.title))
            if member.readOnly || member.userID == api.userID || !allowed { continue }
            let key = issueID()
            grants[key] = DesktopGrant(scope: scope, member: member)
            let next = member.role == .viewer ? "편집 허용…" : "보기로 변경…"
            rows.append(DesktopRow(next, member.email, op: 232, a: key))
            rows.append(DesktopRow("공유 해제…", member.email, op: 231, a: key))
        }
        return PanelResult(rows: rows)
    }

    func copyLink(document: UInt64, row: UInt64) throws -> Data {
        let item = try entry(document)
        guard let space = opened, let library, !item.isPrivateEntry, space.binding.account?.localOnly != true,
              let remote = library.available.first(where: { $0.id == space.binding.workspace }),
              let cached = documents[item.id], cached.revision == item.revision else {
            throw WorkspaceIssue("동기화된 일반 문서를 선택하세요.")
        }
        let uuid = row == 0 ? nil : cached.content.ids[row]
        guard (row == 0 || uuid != nil), let link = remote.link(to: item.id, row: uuid) else {
            throw WorkspaceStoreError.conflict
        }
        return Data(link.string.utf8)
    }

    func followLink(_ text: String, space: OpenWorkspace, library: WorkspaceLibrary) async throws -> PanelResult {
        guard let url = URL(string: text), let link = DocumentLink(url) else { throw AccountError.invalid }
        let choice = try await library.resolve(link)
        let switched = choice.id != space.binding.workspace
        let next = switched ? try await workspaceForTabs(choice, library: library) : space
        try Task.checkCancellation()
        guard opened?.store === space.store, self.api == library.api,
              try next.store.entries().contains(where: { $0.id == link.document && $0.kind == .document })
        else { throw WorkspaceStoreError.conflict }
        if switched { try activate(next, in: library) }
        let id = number(link.document)
        _ = try openDocument(id, reload: false)
        var row: UInt64 = 0
        if let uuid = link.row, let cached = documents[link.document] {
            row = try Outline(data: cached.bytes).rows.first { cached.content.ids[$0.id] == uuid }?.id ?? 0
        }
        return PanelResult(rows: [], switched: switched, jump: id, line: row)
    }
}
