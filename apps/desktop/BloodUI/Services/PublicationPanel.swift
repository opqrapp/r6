import Foundation

struct PublicationDraft {
    enum Password { case keep, change, remove }

    let item: WorkspaceEntry
    let version: String
    let source: String
    var key: UInt64
    var password = Password.keep
    var expiresAt: Int64?
    var duration: Int64?
    var period = ""
    var awaitingPassword = false
    var posted = false
    var page = PublicationPage()

    mutating func setPeriod(_ text: String) throws {
        let durations: [String: Int64] = ["1시간": 3600, "하루": 86400, "일주일": 604800]
        if let seconds = durations[text] {
            duration = seconds
            expiresAt = nil
        } else if text == "무기한" {
            expiresAt = 0
            duration = nil
        } else {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            guard let date = formatter.date(from: text), formatter.string(from: date) == text, date > Date() else {
                throw WorkspaceIssue("지금보다 늦은 종료 시각을 입력하세요.")
            }
            expiresAt = Int64(date.timeIntervalSince1970)
            duration = nil
        }
        period = text
    }

    func mutation(_ request: DesktopRequest) throws -> PublicationRequest {
        let active = !version.isEmpty
        let op = request.command
        guard request.target == key, [159, 160, 240, 247].contains(op),
              (op == 240) == awaitingPassword, active || (op != 160 && op != 247) else {
            throw PublicationFailure.conflict
        }
        if op != 240 && !request.text.utf8.elementsEqual(item.name.utf8) {
            throw WorkspaceIssue("문서 이름을 다시 확인하세요.")
        }
        let settings = password != .keep || duration != nil || expiresAt != nil
        let action: String
        if op == 160 { action = "stop" }
        else if !active { action = "create" }
        else if op == 159 && !settings { action = "update" }
        else if (op == 247 || op == 240) && settings { action = "settings" }
        else { throw PublicationFailure.conflict }
        var update = PublicationRequest(action: action, version: version)
        if update.changesContent { update.source = source }
        if action == "create" || action == "settings" {
            if let expiresAt, expiresAt > 0 && Double(expiresAt) <= Date().timeIntervalSince1970 {
                throw WorkspaceIssue("종료 시각을 다시 선택하세요.")
            }
            update.expiresAt = expiresAt
            update.duration = duration
            if password == .remove { update.password = "" }
            if op == 240 {
                guard password == .change, request.text.utf8.count <= 256,
                      !request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw WorkspaceIssue("공백만으로 된 암호는 사용할 수 없습니다. 256바이트 이내로 입력하세요.")
                }
                update.password = request.text
            }
        }
        return update
    }
}

extension DesktopService {
    func publication(_ request: DesktopRequest, item: WorkspaceEntry, space: OpenWorkspace,
                     library: WorkspaceLibrary) async throws -> PanelResult {
        guard !paused, let account = space.binding.account, !item.isPrivateEntry,
              library.profile.managedOrganization(account.organizationID) != nil else {
            throw PublicationFailure.pending
        }
        let endpoint = try SyncEndpoint(api: library.api, binding: space.binding, accessChecks: library.workspaceChecks)
        let path = "publications/" + item.id
        let document = number(item.id)
        let state = try await endpoint.publication(path, preview: true)
        try Task.checkCancellation()
        guard let current = state.current, opened?.store === space.store, api == library.api, self.library === library,
              !paused, library.profile.managedOrganization(account.organizationID) != nil,
              try entry(document) == item else { throw PublicationFailure.conflict }
        let store = try requireStore(organize: true)
        let op = request.command
        var draft: PublicationDraft
        if op == 0 {
            draft = PublicationDraft(item: item, version: state.version, source: current.source, key: issueID())
        } else {
            guard let previous = publicationDraft, previous.key == request.target, previous.item == item,
                  previous.version == state.version, previous.source == current.source else {
                throw PublicationFailure.conflict
            }
            draft = previous
            draft.key = issueID()
            guard !previous.awaitingPassword || op == 240 else { throw PublicationFailure.conflict }
            switch op {
            case 242: try draft.setPeriod(request.text)
            case 243: draft.password = .change
            case 244:
                guard state.locked, request.text == "해제" else { throw PublicationFailure.conflict }
                draft.password = .remove
            case 245, 246:
                draft.posted = op == 245
                draft.page = PublicationPage()
            case 248: try draft.page.advance(draft.posted ? state.posted ?? current : current)
            case 249: try draft.page.back()
            case 159, 160, 240, 247:
                let update = try previous.mutation(request)
                if update.changesContent {
                    guard let doc = documents[item.id], doc.revision == item.revision, !store.hasPendingWrite,
                          try store.syncVersion(item.id) == current.revision,
                          try store.db.one("SELECT EXISTS(SELECT 1 FROM sync_pending WHERE entry=?)", [item.id],
                                           { try $0.number(0) }) == 0 else { throw PublicationFailure.pending }
                }
                if previous.password == .change && op != 240 && op != 160 {
                    draft.awaitingPassword = true
                    publicationDraft = draft
                    return PanelResult(rows: [DesktopRow(item.name, state.active ? "접근 설정 변경" : "문서 전체와 첨부 웹 게시"),
                                              DesktopRow("암호 입력 후 적용…", draft.period, op: 240, a: draft.key),
                                              DesktopRow("취소", op: 146)])
                }
                publicationDraft = nil
                let result = try await endpoint.publication(path, mutation: update)
                try Task.checkCancellation()
                guard opened?.store === space.store, self.library === library else { throw PublicationFailure.conflict }
                var rows = [DesktopRow(result.active ? "게시 설정을 적용했습니다." : "게시를 중단했습니다.", item.name)]
                if let url = result.url { rows.append(DesktopRow("웹 주소 복사", url.absoluteString, op: 241, a: document)) }
                rows.append(DesktopRow("게시 상태 새로 고침", op: 146))
                return PanelResult(rows: rows)
            default: throw AccountError.invalid
            }
        }
        let review = try await PublicationReview.compare(current, to: state.posted)
        try Task.checkCancellation()
        guard opened?.store === space.store, self.library === library else { throw PublicationFailure.conflict }
        publicationDraft = draft
        return PanelResult(rows: draft.rows(state, review: review, document: document))
    }
}

private extension PublicationDraft {
    func rows(_ state: PublicationState, review: PublicationReview, document: UInt64) -> [DesktopRow] {
        var rows = [DesktopRow(item.name, state.active ? "웹 게시 중" : "비공개")]
        if let url = state.url { rows.append(DesktopRow("웹 주소 복사", url.absoluteString, op: 241, a: document)) }
        let locked = password == .change || state.locked && password == .keep
        let deadline = state.expiresAt == 0 ? "무기한" : Date(timeIntervalSince1970: Double(state.expiresAt)).formatted()
        rows.append(DesktopRow("게시 기간…", period.isEmpty ? deadline : period, op: 242, a: key))
        rows.append(DesktopRow(state.locked ? "암호 변경" : "암호 설정", password == .change ? "확정 후 보안 입력" : "",
                               op: 243, a: key))
        if state.locked { rows.append(DesktopRow("암호 해제…", "링크가 있으면 누구나 열람", op: 244, a: key)) }
        rows.append(DesktopRow(locked ? "암호를 아는 사람만 열람" : "링크로 누구나 열람", review.current.scope))
        if let removed = review.removedFiles { rows.append(DesktopRow("기존 첨부 확인", removed)) }
        if state.active && (password != .keep || !period.isEmpty) {
            rows.append(DesktopRow("접근 설정 적용…", item.name, op: 247, a: key))
        } else if !state.active || review.changed {
            rows.append(DesktopRow(state.active ? "변경 내용 게시…" : "문서 전체와 첨부 게시…", item.name, op: 159, a: key))
        }
        if state.active {
            rows.append(DesktopRow("게시 중단…", "기존 주소에서 더 이상 열람할 수 없습니다.", op: 160, a: key))
            rows.append(DesktopRow(posted ? "현재 원본 보기" : "게시본 보기", "변경 \(review.changes.count)행",
                                   op: posted ? 246 : 245, a: key))
        }
        rows.append(DesktopRow("설정 초기화", op: 146))
        rows += page.rows(review, posted: posted, key: key)
        return rows
    }
}
