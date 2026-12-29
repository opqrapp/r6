import AppKit

struct TransferReview {
    let roots: [WorkspaceEntry]
    let items: [WorkspaceEntry]
    let links: [String: [WorkspaceEntry]]
    let added: Set<String>
    let title: String
    var detail: String
    let move: Bool
    var names: [String: String]
    var request: WorkspaceTransferRequest?
    var result: WorkspaceTransferResult?

    var verb: String { move ? "이동" : "복사" }

    static func scope(from: String, to: String, personal: String, move: Bool, sourceShared: Bool = false) -> String {
        if from == to && !sourceShared { return "공유 범위가 같아요" }
        if to == personal { return move ? "현재 나만 볼 수 있어요" : "사본은 현재 나만 볼 수 있어요" }
        return move ? "팀 전원이 편집할 수 있어요" : "팀 전원이 사본을 편집할 수 있어요"
    }

    static func localNames(_ roots: [WorkspaceEntry], parent: String?, entries: [WorkspaceEntry]) -> [String: String] {
        var occupied = entries
        var names = [String: String]()
        for item in roots {
            let name = WorkspaceFileTransfer(source: item, move: false).pasteName(in: occupied, parent: parent)
            names[item.id] = name
            occupied.append(WorkspaceEntry(id: item.id, parent: parent, name: name, kind: item.kind))
        }
        return names
    }

    @MainActor
    func lines(locked: Bool, blocked: Bool = false) throws -> [TransferSheet.Line] {
        var lines = [TransferSheet.Line]()
        let rootIDs = Set(roots.map(\.id))
        for item in items {
            let name = names[item.id] ?? item.name
            let rename = item.name == name ? name : "\(item.name) → \(name)"
            let label = rootIDs.contains(item.id) ? rename : "   \(rename)"
            let symbol = item.kind == .folder ? "folder" : item.kind == .file ? "doc" : "doc.text"
            let canRemove = !locked && added.contains(item.id)
            lines.append(.init(name: label, symbol: symbol, button: canRemove ? "제외" : nil,
                               action: canRemove ? .exclude(item.id) : nil))
            if blocked { continue }
            for target in links[item.id] ?? [] {
                let prefix = move ? "" : "사본에서 "
                let type = target.kind == .document ? "페이지" : "파일"
                let text = "\(prefix)‘\(target.name)’ \(type) 링크가 끊겨요."
                let include = !locked && !target.isDraft && target.kind != .folder
                lines.append(.init(name: text, symbol: "exclamationmark.triangle",
                                   button: include ? "함께 \(verb)" : nil, action: include ? .include(target) : nil,
                                   warning: true))
                guard lines.count <= 1024 else { throw SyncFailure.size }
            }
        }
        guard lines.count <= 1024 else { throw SyncFailure.size }
        return lines
    }

    @MainActor
    func present(on window: NSWindow, blocked: Bool = false) async throws -> TransferSheet.Decision {
        let locked = blocked || result?.approval == "approved"
        let text = blocked ? "공간 전체를 외부인과 공유 중이라 \(verb)할 수 없어요." : detail
        let accept = result?.approval == "required" ? "\(verb) 승인 요청" : "\(roots.count)개 \(verb)"
        let sheet = try TransferSheet(title: title, detail: text, lines: lines(locked: locked, blocked: blocked),
                                      button: blocked ? "다른 위치 선택" : accept)
        let answer = await sheet.present(on: window)
        return blocked ? .cancel : answer
    }

    @MainActor
    func pending(_ id: String, from source: TransferWorkspace, on window: NSWindow, api: AccountAPI) async throws {
        let sheet = try TransferSheet(title: title, detail: "\(source.group.name) 관리자 승인 대기 중",
                                      lines: lines(locked: true), button: "닫기", cancel: "요청 취소",
                                      dismiss: .confirm)
        if case .cancel = await sheet.present(on: window) {
            try await api.cancelTransfer(id, from: source.id)
        }
    }
}
