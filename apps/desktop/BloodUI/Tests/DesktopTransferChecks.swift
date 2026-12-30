#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func transfers(_ source: WorkspaceStore) throws {
        let url = source.url.deletingLastPathComponent().appending(component: "target.r6workspace")
        let target = try WorkspaceStore(url: url, create: true)
        let folder = try source.create(.folder, name: "옮길 폴더", parent: nil)
        let file = try source.create(.document, name: "한글 문서", parent: folder.id,
                                     rows: [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "확인")])])
        let copy = try TransferPlan(source: source, target: target, root: folder, move: false)
        try check(copy.items.count == 2)
        let rows = copy.rows(title: "대상", scope: "개인", key: 123)
        try check(rows.last?.op == 188 && rows.last?.a == 123)
        try check(rows.last?.title == "1개 복사" && rows.last?.detail == "원본은 유지됩니다.")
        try check(rows.map(\.b) == [0, 2, 1, 0])
        try checkCancelledReview(copy, target: target)
        try copy.commitLocal(source, target)
        try check(source.entries().contains(file))
        let entries = try target.entries()
        guard let inserted = entries.first(where: { $0.name == file.name }) else {
            throw WorkspaceStoreError.invalidEntry
        }
        try check(inserted.id != file.id && entries.contains { $0.id == inserted.parent && $0.name == folder.name })
        try check(target.load(inserted.id).rows.first?.content.first?.text == "확인")
        let folderTarget = try target.create(.folder, name: "하위 대상", parent: nil)
        let sibling = try source.create(.document, name: "한글 문서", parent: nil)
        let group = try TransferPlan(source: source, target: target, root: file, move: false,
                                     including: [sibling], folder: folderTarget)
        try check(group.names[sibling.id] == "한글 문서 복사")
        let groupRows = group.rows(title: "대상", scope: "개인", key: 125)
        try check(groupRows.first?.title == "대상  ›  하위 대상" && groupRows.last?.title == "2개 복사")
        try group.commitLocal(source, target)
        try check(target.entries().filter { $0.parent == folderTarget.id }.count == 2)
        try check((try? group.commitLocal(source, target)) == nil)
        let stale = try TransferPlan(source: source, target: target, root: folder, move: true)
        try check(stale.names[folder.id] == "옮길 폴더 복사")
        _ = try source.create(.document, name: "검토 후 추가", parent: folder.id)
        let rejected = (try? stale.commitLocal(source, target)) == nil
        try check(rejected && source.entries().contains(file))
        let move = try TransferPlan(source: source, target: target, root: folder, move: true)
        let confirm = move.rows(title: "대상", scope: "개인", key: 124).last
        try check(confirm?.op == 189 && confirm?.title == "1개 이동" && confirm?.detail == "원본이 제거됩니다.")
        try checkApprovalRows(move)
        try move.commitLocal(source, target)
        try check(!source.entries().contains(file))
        try check(target.entries().count == 8)
    }

    private func checkCancelledReview(_ plan: TransferPlan, target: WorkspaceStore) throws {
        let destination = WorkspaceChoice(id: target.id, name: target.name, organizationID: "다른 조직",
                                          remote: nil, copy: nil, isDefault: false)
        let selection = DesktopTransfer.Selection(root: plan.root, document: 0, destination: destination, move: false)
        service.transfer.choices[123] = selection
        service.transfer.review = .init(selection: selection, plan: plan, key: 124, title: "대상")
        try call(647)
        try check(service.transfer.choices.isEmpty && service.transfer.review == nil)
        try check(target.entries().isEmpty)
    }

    private func checkApprovalRows(_ plan: TransferPlan) throws {
        let request = WorkspaceTransferRequest(destination: plan.destinationID, parent: plan.folder?.id,
                                               entries: plan.roots.map(\.id), move: plan.move, sourceSeq: 1,
                                               destinationSeq: 1, private: [:])
        let ids = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.id, UUID().uuidString) })
        let names = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.id, plan.names[$0.id] ?? $0.name) })
        for state in ["required", "pending", "approved"] {
            var preview = plan
            let result = WorkspaceTransferResult(token: "검토", names: names, ids: ids, externalLinks: 0,
                                                 sourceShared: true, sourceRetained: false,
                                                 approval: state, approvalID: "신청")
            try preview.prepare(request, result: result)
            let rows = preview.rows(title: "대상", scope: "조직", key: 17)
            if state == "pending" {
                try check(!rows.contains { $0.op == 188 || $0.op == 189 })
            } else {
                let label = state == "required" ? "이동 승인 요청" : "1개 이동"
                try check(rows.last?.title == label && rows.last?.op == 189)
            }
        }
    }
}
#endif
