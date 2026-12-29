import AppKit

enum TransferReviewer {
    case administrator, requester
}

private struct TransferApproval: Decodable, Sendable {
    let id: String
    let requester: String
    let destination: String
    let names: [String]
    let move: Bool
    let approved: Bool

    var verb: String { move ? "이동" : "복사" }
    var status: String { approved ? "승인됨" : "승인 대기" }
}

private enum TransferDecision: String {
    case approve, reject, cancel
}

private extension AccountAPI {
    func transferApprovals(in space: String) async throws -> [TransferApproval] {
        guard UUID(uuidString: space)?.uuidString == space else { throw AccountError.invalid }
        let data = try await send("GET", path: "workspaces/" + space + "/transfer-approvals")
        let list = try AccountHTTP.decode([TransferApproval].self, from: data)
        var ids = Set<String>()
        guard list.count <= 96, list.allSatisfy({
            UUID(uuidString: $0.id)?.uuidString == $0.id && ids.insert($0.id).inserted &&
                !$0.requester.isEmpty && !$0.destination.isEmpty && !$0.names.isEmpty
        }) else { throw AccountError.invalid }
        return list
    }
}

extension NavigationSidebar {
    func transferReviewer(for choice: WorkspaceChoice, library: WorkspaceLibrary) -> TransferReviewer? {
        guard WorktreeProfile.current?.isSync != false, !library.offline,
              choice.organizationID != library.profile.personalOrganizationID, choice.copy?.isRecovery != true,
              let space = choice.remote, space.published, space.deleted != true, space.documentID == nil,
              space.id == choice.id, space.organizationID == choice.organizationID,
              let group = library.profile.organizations.first(where: { $0.id == space.organizationID }) else { return nil }
        if group.role == "admin", space.canManage == true, space.role == .owner { return .administrator }
        if group.role == "member", space.inherited == true, space.role == .editor { return .requester }
        return nil
    }

    @objc func showTransferApprovals(_ item: NSMenuItem) {
        guard let choice = item.representedObject as? WorkspaceChoice,
              let library = explorerLibrary, let role = transferReviewer(for: choice, library: library),
              let owner = controller, let app = owner.finding.application, app.current === library,
              let window = owner.window, window.attachedSheet == nil, app.operation == nil else { return }
        app.runOperation { [weak self, weak app, weak owner] current in
            guard let self, let app, let owner, current === library else { return }
            @MainActor func validate() throws {
                try app.requireOpen(owner, library: library)
                let latest = try library.currentChoice(choice)
                guard self.explorerLibrary === library, latest.name == choice.name,
                      self.transferReviewer(for: latest, library: library) == role else {
                    throw WorkspaceIssue("워크스페이스나 권한이 바뀌었습니다. 요청 목록을 다시 여세요.")
                }
            }
            try validate()
            let list = try await library.api.transferApprovals(in: choice.id)
            try validate()
            guard let group = library.profile.organizations.first(where: { $0.id == choice.organizationID }) else {
                throw AccountError.notFound
            }
            let source = library.profile.organizationTitle(group) + " › " + choice.name
            guard let request = await Self.chooseApproval(list, source: source, window: window) else { return }
            try validate()
            guard let decision = await Self.reviewApproval(request, source: source, role: role, window: window) else {
                return
            }
            try validate()
            do {
                if decision == .cancel {
                    try await library.api.cancelTransfer(request.id, from: choice.id)
                } else {
                    let body = try JSONEncoder().encode(["id": request.id, "action": decision.rawValue])
                    _ = try await library.api.send("POST", path: "workspaces/" + choice.id + "/transfer-approvals",
                                                   body: body)
                }
            } catch AccountError.rejected(409) {
                throw WorkspaceIssue("요청이 만료되었거나 이미 처리됐습니다. 요청 목록을 다시 여세요.")
            }
        }
    }

    private static func chooseApproval(_ list: [TransferApproval], source: String,
                                       window: NSWindow) async -> TransferApproval? {
        if list.count == 1 { return list.first }
        let alert = NSAlert()
        alert.messageText = source + " · 이동·복사 요청"
        if list.isEmpty {
            alert.informativeText = "표시할 요청이 없습니다."
            alert.addButton(withTitle: "닫기")
            _ = await alert.beginSheetModal(for: window)
            return nil
        }
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 360, height: 26))
        picker.font = .r6Font()
        picker.setAccessibilityLabel("검토할 요청")
        for request in list {
            let name = request.names.first ?? ""
            let title = "\(request.status) · \(request.verb) · \(name) · \(request.requester)"
            let option = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            option.representedObject = request
            option.toolTip = request.destination
            picker.menu?.addItem(option)
        }
        picker.selectItem(at: 0)
        alert.accessoryView = picker
        alert.addButton(withTitle: "요청 보기")
        alert.addButton(withTitle: "닫기").keyEquivalent = "\u{1b}"
        guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return nil }
        return picker.selectedItem?.representedObject as? TransferApproval
    }

    private static func reviewApproval(_ request: TransferApproval, source: String, role: TransferReviewer,
                                       window: NSWindow) async -> TransferDecision? {
        let alert = NSAlert()
        alert.messageText = "\(request.names.count)개 항목 \(request.verb) 요청 · \(request.status)"
        let details: String
        switch (role, request.approved) {
        case (.administrator, false):
            details = "승인하면 요청자가 아래 항목을 한 번 \(request.verb)할 수 있습니다."
        case (.administrator, true):
            details = "승인을 취소하면 요청자가 다시 승인을 받아야 합니다."
        case (.requester, false):
            details = "승인 후 같은 파일과 위치로 다시 \(request.verb)하세요."
        case (.requester, true):
            details = "같은 파일과 위치로 다시 \(request.verb)하세요."
        }
        alert.informativeText = "\(request.requester)\n\(source) → \(request.destination)\n\n\(details)"
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 360, height: CGFloat(min(8, request.names.count)) * 22 + 12)
        guard let names = scroll.documentView as? NSTextView else { return nil }
        names.isEditable = false
        names.font = .r6Font()
        names.textContainerInset = NSSize(width: 5, height: 5)
        names.string = request.names.joined(separator: "\n")
        names.setAccessibilityLabel("요청 항목")
        alert.accessoryView = scroll
        alert.addButton(withTitle: "닫기").keyEquivalent = "\u{1b}"
        if role == .administrator && !request.approved {
            alert.addButton(withTitle: "승인")
            alert.addButton(withTitle: "거절").hasDestructiveAction = true
            switch await alert.beginSheetModal(for: window) {
            case .alertSecondButtonReturn: return .approve
            case .alertThirdButtonReturn: return .reject
            default: return nil
            }
        }
        let title = role == .administrator ? "승인 취소" : "요청 취소"
        alert.addButton(withTitle: title).hasDestructiveAction = true
        guard await alert.beginSheetModal(for: window) == .alertSecondButtonReturn else { return nil }
        return role == .administrator ? .reject : .cancel
    }
}
